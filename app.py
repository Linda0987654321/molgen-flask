"""MolGen's local Flask application and page routes."""

import csv
import io
import os
from datetime import timedelta
from pathlib import Path
import secrets
from tempfile import TemporaryDirectory
from time import time
from urllib.parse import urlsplit

import click
from dotenv import load_dotenv, set_key
from flask import (
    Flask, abort, jsonify, make_response, redirect, render_template,
    request, session, url_for,
)
from mysql.connector import Error as MySQLError
from werkzeug.security import check_password_hash, generate_password_hash

import database
from search import clean_criteria, prepare_rows, run_search

ENV_FILE = Path(__file__).resolve().parent / ".env"


def create_app(test_config=None):
    """Configure Flask, its database connection and the URL routes."""
    load_dotenv(ENV_FILE)
    app = Flask(__name__)
    app.config.from_mapping(
        SECRET_KEY=os.getenv("MOLGEN_SECRET_KEY") or secrets.token_hex(32),
        SITE_PASSWORD_HASH=os.getenv("MOLGEN_SITE_PASSWORD_HASH", ""),
        SESSION_COOKIE_NAME="molgen_session",
        SESSION_COOKIE_HTTPONLY=True,
        SESSION_COOKIE_SAMESITE="Lax",
        SESSION_REFRESH_EACH_REQUEST=False,
        IDLE_TIMEOUT_SECONDS=15 * 60,
        PERMANENT_SESSION_LIFETIME=timedelta(hours=8),
        MAX_CONTENT_LENGTH=16_384,
        MYSQL={
            "host": os.getenv("DB_HOST", "127.0.0.1"),
            "port": int(os.getenv("DB_PORT", "3306")),
            "database": os.getenv("DB_NAME", "Molecular_Genetics"),
            "user": os.getenv("DB_USER", "molgen_app"),
            "password": os.getenv("DB_PASSWORD", ""),
        },
    )
    if test_config:
        app.config.update(test_config)
    app.teardown_appcontext(database.close_connection)
    app.jinja_env.globals["csrf_token"] = csrf_token
    app.jinja_env.filters["display_date"] = format_date

    # Login, API, HTML pages and downloads all share the same access check.
    @app.before_request
    def check_access():
        if request.endpoint in {"login", "static", None}:
            return None
        is_session_check = request.endpoint in {"session_status", "session_activity"}
        if session.get("signed_in"):
            if seconds_left() > 0:
                if not is_session_check:
                    session["last_activity"] = time()
                return None
            session.clear()
            if is_session_check or request.path.startswith("/api/"):
                return jsonify(error="Your session expired."), 401
            return redirect(url_for("login", expired=1, next=request.full_path.rstrip("?")))
        if is_session_check or request.path.startswith("/api/"):
            return jsonify(error="Sign in to access the MolGen API."), 401
        return redirect(url_for("login", next=request.full_path.rstrip("?")))

    @app.after_request
    def protect_response(response):
        if request.endpoint != "static":
            response.headers["Cache-Control"] = "no-store"
        response.headers["X-Content-Type-Options"] = "nosniff"
        response.headers["Referrer-Policy"] = "no-referrer"
        response.headers["Content-Security-Policy"] = (
            "default-src 'self'; object-src 'none'; base-uri 'none'; "
            "frame-ancestors 'none'; form-action 'self'"
        )
        return response

    @app.route("/login", methods=["GET", "POST"])
    def login():
        error = ""
        next_page = local_path(request.values.get("next", "")) or url_for("index")
        configured = bool(app.config["SITE_PASSWORD_HASH"])
        if request.method == "POST":
            validate_csrf()
            password = request.form.get("password", "")
            if configured and len(password) <= 512 and check_password_hash(app.config["SITE_PASSWORD_HASH"], password):
                session.clear()
                session["signed_in"] = True
                session.permanent = True
                session["last_activity"] = time()
                return redirect(next_page)
            error = "The password was incorrect." if configured else ""
        return render_template(
            "login.html", error=error, next_page=next_page, configured=configured,
            expired=request.args.get("expired") == "1",
        )

    def seconds_left():
        return max(0, app.config["IDLE_TIMEOUT_SECONDS"] - (time() - session.get("last_activity", 0)))

    @app.get("/session/status")
    def session_status():
        # Checking an idle tab does not extend the session.
        return jsonify(seconds=seconds_left())

    @app.post("/session/activity")
    def session_activity():
        # This is sent only in response to interaction with the page.
        validate_csrf()
        session["last_activity"] = time()
        return jsonify(seconds=seconds_left())

    @app.post("/logout")
    def logout():
        validate_csrf()
        session.clear()
        return redirect(url_for("login"))

    # The search form uses GET, so a search can be bookmarked and opened directly.
    @app.get("/")
    def index():
        # The same route renders the initial page and handles submissions.
        criteria = clean_criteria(request.args)
        attempted = any(criteria[key] for key in ("gene", "position", "hgvs", "family_id")) or "search" in request.args
        rows, label, error = [], "", ""
        if attempted:
            try:
                rows, label = run_search(criteria)
            except ValueError as exc:
                error = str(exc)
        return render_template(
            "home.html", criteria=criteria, attempted=attempted, rows=rows, label=label, error=error,
        )

    @app.get("/families/<int:family_id>")
    def family_detail(family_id):
        family = database.family_record(family_id)
        if family is None:
            abort(404)
        rows = prepare_rows(database.family_findings(family_id))
        return render_template("family.html", family=family, rows=rows)

    @app.get("/genes/<symbol>")
    def gene_detail(symbol):
        gene = database.gene_record(symbol.upper())
        if gene is None:
            abort(404)
        panels = database.panels_for_gene(gene["gene_symbol"])
        selected_code = request.args.get("panel", "").upper()
        # A gene can occur on multiple panels. Prefer the panel from the clicked row.
        selected_panel = next((panel for panel in panels if panel["panel_code"] == selected_code), None)
        if selected_panel is None and panels:
            selected_panel = panels[0]
        genes = []
        if selected_panel:
            code = selected_panel["panel_code"]
            genes = database.panel_gene_counts(code)
        max_count = max((row["pathogenic_or_likely_pathogenic_patients"] for row in genes), default=0)
        max_count = max(max_count, 1)
        return render_template(
            "gene.html", gene=gene, panels=panels, selected_panel=selected_panel,
            genes=genes, max_count=max_count,
        )

    # Public links use the full HGVS name. Old bookmarks resolve through the database ID.
    @app.get("/variants/<int:variant_id>")
    def legacy_variant_detail(variant_id):
        variant = database.variant_record(variant_id)
        if variant is None:
            abort(404)
        return redirect(url_for("variant_detail", hgvs=variant["variant_hgvs"]), code=308)

    @app.get("/variants/<path:hgvs>")
    def variant_detail(hgvs):
        variant = database.variant_record_by_hgvs(hgvs)
        if variant is None:
            abort(404)
        top = database.top_variants(variant["gene_symbol"])
        return render_template("variant.html", variant=variant, top=top)

    @app.get("/samples/<int:sample_id>/storage.csv")
    def export_storage(sample_id):
        location = database.sample_location(sample_id)
        if location is None:
            abort(404)
        # Keep the patient identifiers and storage coordinates tied to this exact specimen.
        stream = io.StringIO(newline="")
        writer = csv.writer(stream)
        columns = (
            "sample_id", "first_name", "last_name", "birth_date",
            "freezer_number", "rack_number", "box_number", "position_number",
        )
        writer.writerow(columns)
        writer.writerow([spreadsheet_cell(location[column]) for column in columns])
        response = make_response(stream.getvalue())
        response.mimetype = "text/csv"
        response.headers["Content-Disposition"] = f'attachment; filename="sample-{sample_id}-storage.csv"'
        return response

    @app.get("/api/v1/search")
    def api_search():
        # Share input validation, filtering and sorting with the HTML route.
        try:
            rows, label = run_search(clean_criteria(request.args))
        except ValueError as exc:
            return jsonify(error=str(exc)), 400
        for row in rows:
            for key in ("birth_date", "run_date"):
                if row.get(key) is not None:
                    row[key] = row[key].isoformat()
        return jsonify(query=label, count=len(rows), results=rows)

    @app.get("/api/v1/variants/<path:hgvs>")
    def api_variant(hgvs):
        # Use the same exact HGVS lookup as the variant page.
        variant = database.variant_record_by_hgvs(hgvs)
        if variant is None:
            return jsonify(error="No variant matches that HGVS name."), 404
        return jsonify(variant=variant)

    @app.get("/help")
    def help_page():
        return render_template("help.html")

    @app.get("/about")
    def about():
        return render_template("about.html")

    @app.get("/contact")
    def contact():
        return render_template("contact.html")

    # Browser errors get a readable page. API errors stay machine readable.
    @app.errorhandler(404)
    def not_found(_error):
        if request.path.startswith("/api/"):
            return jsonify(error="That API endpoint was not found."), 404
        return render_template("error.html", title="Page not found", message="Check the address or return to search."), 404

    @app.errorhandler(400)
    def bad_request(_error):
        if request.path.startswith("/api/"):
            return jsonify(error="Invalid request."), 400
        return render_template("error.html", title="Invalid request", message="Reload the page and try again."), 400

    @app.errorhandler(MySQLError)
    def unavailable(error):
        app.logger.error("MySQL request failed (error code %s).", error.errno)
        message = "Check that MySQL is running, then verify the connection with the check-db command."
        if request.path.startswith("/api/"):
            return jsonify(error=message), 503
        return render_template("error.html", title="Database unavailable", message=message), 503

    # These CLI commands only configure the app or read the database.
    @app.cli.command("setup-login")
    def setup_login():
        """Write a site password hash and a fresh session key to the local .env."""
        password = click.prompt("Choose a site password", hide_input=True, confirmation_prompt=True)
        if not 8 <= len(password) <= 512:
            raise click.ClickException("Use a site password between 8 and 512 characters.")
        try:
            save_site_login(password)
        except OSError as exc:
            raise click.ClickException(
                f"Couldn't save .env. Check that the file is writable and close other apps "
                f"that may be locking it, then try again. ({exc.strerror})"
            ) from exc
        click.echo("Saved the site login in .env. Restart Flask if it is running.")

    @app.cli.command("check-db")
    def check_db():
        """Read the database counts using the configured MySQL connection."""
        try:
            counts = database.overview_counts()
            database.read_rows("SELECT family_id, analysis_type, index_analysis_id FROM analyses LIMIT 1")
            database.read_rows("SELECT ensembl_variant_id FROM variants LIMIT 1")
        except MySQLError as exc:
            raise click.ClickException(f"MySQL error {exc.errno}: {exc.msg}") from exc
        click.echo(", ".join(f"{counts[key]} {key}" for key in ("patients", "families", "variants", "panels")))

    return app


def save_site_login(password):
    try:
        original = ENV_FILE.read_bytes()
    except FileNotFoundError:
        original = None

    # Prepare both edits before touching the project file. OneDrive can deny the
    # atomic replacement python-dotenv uses, even when the existing file is writable.
    with TemporaryDirectory(prefix="molgen-login-") as directory:
        staged = Path(directory) / "settings"
        staged.write_bytes(original or b"")
        set_key(staged, "MOLGEN_SITE_PASSWORD_HASH", generate_password_hash(password))
        set_key(staged, "MOLGEN_SECRET_KEY", secrets.token_hex(32))
        updated = staged.read_bytes()

    if original is None:
        with ENV_FILE.open("xb") as destination:
            destination.write(updated)
        return

    with ENV_FILE.open("r+b") as destination:
        if destination.read() != original:
            raise click.ClickException(".env changed during setup. Run setup-login again.")
        destination.seek(0)
        destination.write(updated)
        destination.truncate()


def csrf_token():
    # A random token ties each state-changing form submission to its browser session.
    if "csrf_token" not in session:
        session["csrf_token"] = secrets.token_urlsafe(32)
    return session["csrf_token"]


def validate_csrf():
    expected = session.get("csrf_token")
    supplied = request.form.get("csrf_token", "")
    if not expected or not secrets.compare_digest(expected.encode(), supplied.encode()):
        abort(400)


def local_path(value):
    # Return-to links may go to paths within this app only.
    if not value.startswith("/") or value.startswith("//") or "\\" in value or any(ord(char) < 32 for char in value):
        return ""
    parsed = urlsplit(value)
    return value if not parsed.netloc and not parsed.scheme else ""


def format_date(value):
    return value.isoformat() if value else "—"


def spreadsheet_cell(value):
    if isinstance(value, str) and value.lstrip().startswith(("=", "+", "-", "@")):
        return "'" + value
    return value
