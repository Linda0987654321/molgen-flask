# MolGen Mutation Search Tool

MolGen is a local Flask app for the fictional MySQL database `molecular_genetics`. Each demo family has one initial NGS panel. Tested relatives have targeted Sanger analyses against the known family variant.

## Update an existing MolGen installation

1. If `molecular_genetics` is absent on your MySQL server, import the dump as described in step 3. If you already have the current demo database, skip the import.
2. Give your existing app account read access to `molecular_genetics` using the `GRANT SELECT` statement in step 3. Set `DB_NAME=molecular_genetics` in your existing `.env` and keep your own credentials. Run the database check and restart Flask.

## Set up on Windows in VS Code

### 1. Open the project and check your tools

Open the molgen-flask folder in VS Code with **File → Open Folder**. Open **Terminal → New Terminal** and use PowerShell. You'll need Python 3.11 or newer, MySQL Server 8.0, and a local MySQL account. MySQL Workbench is useful for database setup. The Microsoft Python extension in VS Code helps with navigation and debugging.

Run `python --version` to check Python. If Windows recognizes `py` instead, use `py -3 -m venv .venv` in the next step.

### 2. Install the Python packages

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
Copy-Item .env.example .env
```

Run the copy command on your first setup. The examples call the virtual environment's Python directly, so PowerShell activation is optional. In VS Code, **Python: Select Interpreter** lets you select `.venv\Scripts\python.exe`.

### 3. Import the demo database and configure MySQL access

Open [`database/Molecular_Genetics_dump.sql`](database/Molecular_Genetics_dump.sql) in MySQL Workbench using an administrator connection. The dump creates `molecular_genetics` and loads the structure and fictional rows for all 14 tables.

Import on a MySQL server where `molecular_genetics` is absent. The dump contains `DROP TABLE IF EXISTS` statements that can replace tables in an existing schema. In Workbench, enable **Query → Stop Script Execution On Errors**, then click the first lightning bolt with no text selected to run the entire script.

The app uses read-only SQL. To give it a separate local reader, run the following in Workbench as an administrator. Choose your own MySQL password before running it.

```sql
CREATE USER 'molgen_app'@'127.0.0.1' IDENTIFIED BY 'replace-this-with-your-own-password';
GRANT SELECT ON molecular_genetics.* TO 'molgen_app'@'127.0.0.1';
```

Open `.env` and set `DB_USER` and `DB_PASSWORD` to the MySQL account details. Use quotes around the value if your password contains spaces or `#`. Set `DB_NAME=molecular_genetics` to match the dump. The connection defaults to `127.0.0.1:3306`.

```powershell
.\.venv\Scripts\python.exe -m flask --app app check-db
```

The supplied dataset reports 243 patients, 55 families, 39 variants, and 6 panels. If the check fails, verify that the MySQL server is running, that the SQL was imported, and that the connection details match your local account.

### 4. Set the website password and start Flask

```powershell
.\.venv\Scripts\python.exe -m flask --app app setup-login
.\.venv\Scripts\python.exe -m flask --app app run --host 127.0.0.1 --port 5000
```

The first command prompts for a **site password** and stores a password hash and a session key in `.env`. The website and MySQL passwords are separate. Each person running MolGen creates their own `.env` from `.env.example`. Keep `.env` private. Git ignores it.

Open [http://127.0.0.1:5000](http://127.0.0.1:5000) and sign in with the site password. Press **Ctrl+C** in the terminal when you're done. If port 5000 is in use, use `--port 5001` and open port 5001 in the browser.

The supplied run command binds the app to this computer using Flask's local development server and HTTP. A hospital deployment would require its own private hosting, HTTPS, individual accounts and permissions, and encrypted database storage and backups.

MolGen signs out after 15 minutes of inactivity. The open page returns to sign-in when the session expires.

## Try these features

| Try | What you'll see |
|---|---|
| Gene `BRCA1` and coding position `c.69` | Findings and documented negative target tests for the `c.68_69del` deletion spanning position 69 |
| Full HGVS `NM_007294.4:c.68_69del` | Findings and documented negative target tests for that transcript and variant |
| Family ID `1` | The family's detected and negative test results |
| Click **MLH1** in a result row | Distinct-patient counts by gene for Lynch syndrome |
| `MLH1` variant `NM_000249.4:c.1989+1G>A` | The selected variant's rank, including when it falls below the top ten |
| **Download CSV** beside a result | The exact sample's ID, patient name and birth date, freezer, rack, box, and position |
| **Export results to CSV** | The visible rows in their current sort order |

The home route shows the empty form at `/`. Submitting the BRCA1 form with coding position c.69 opens [the results on the same page](http://127.0.0.1:5000/?search=1&gene=BRCA1&position=c.69#results). The search URL can be bookmarked and opened after signing in. In a signed-in browser, try [the JSON endpoint](http://127.0.0.1:5000/api/v1/search?gene=BRCA1&position=c.69) or change the query to `family_id=1` or `hgvs=NM_007294.4%3Ac.68_69del`. For a single variant, use [the HGVS lookup endpoint](http://127.0.0.1:5000/api/v1/variants/NM_007294.4:c.68_69del). The variant page uses the same HGVS name at `/variants/NM_007294.4:c.68_69del`. The search API also supports `filter_family`, `sort` (`coding`, `patient`, `family`, or `sample`), and `order` (`asc` or `desc`).

## Follow the code

- `app.py` connects URLs to page functions and handles login, sessions, API responses, and downloads.
- `database.py` opens the database connection and holds the parameterized MySQL queries. The queries join and aggregate data directly from the demo tables.
- `search.py` validates the search fields and derives numeric coding positions from the HGVS text. It sorts and filters the rows for both the HTML results and the API.
- `templates/` contains the Jinja HTML. The templates render the rows supplied by Flask and share the result table across pages.
- `static/style.css` handles layout and styling. `static/site.js` handles the column menus, results export, and browser sign-out when the server's idle timeout expires.

[Flask quickstart](https://flask.palletsprojects.com/en/stable/quickstart/) · [Python environments in VS Code](https://code.visualstudio.com/docs/python/environments)
