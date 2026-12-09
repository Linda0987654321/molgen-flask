"""MySQL reads for the MolGen website."""

import mysql.connector
from flask import current_app, g


def get_connection():
    # Flask's g belongs to this request. Reuse one connection across its queries.
    if "mysql" not in g:
        g.mysql = mysql.connector.connect(
            **current_app.config["MYSQL"],
            connection_timeout=5,
            autocommit=True,
        )
    return g.mysql


def close_connection(_error=None):
    connection = g.pop("mysql", None)
    if connection is not None:
        connection.close()


def read_rows(sql, parameters=()):
    # %s placeholders keep form inputs separate from the SQL text.
    with get_connection().cursor(dictionary=True) as cursor:
        cursor.execute(sql, parameters)
        return cursor.fetchall()


def read_one(sql, parameters=()):
    rows = read_rows(sql, parameters)
    return rows[0] if rows else None


def overview_counts():
    return read_one("""
        SELECT (SELECT COUNT(*) FROM patients) AS patients,
               (SELECT COUNT(*) FROM families) AS families,
               (SELECT COUNT(*) FROM variants) AS variants,
               (SELECT COUNT(*) FROM test_panels) AS panels
    """)


def gene_findings(symbol):
    return read_rows(
        "SELECT * FROM v_variant_findings WHERE gene_symbol = %s",
        (symbol,),
    )


def hgvs_findings(hgvs):
    return read_rows("""
        SELECT f.* FROM v_variant_findings AS f
        WHERE UPPER(f.variant_hgvs) = UPPER(%s)
    """, (hgvs,))


def family_record(family_id):
    return read_one("""
        SELECT f.family_id, v.variant_id, v.gene_symbol, v.variant_hgvs
        FROM families AS f LEFT JOIN variants AS v ON v.variant_id = f.familial_variant_id
        WHERE f.family_id = %s
    """, (family_id,))


def family_findings(family_id):
    # Start from the family tests so a negative analysis still appears.
    # An observed variant and a test's target variant have different meanings.
    return read_rows("""
        SELECT t.*, p.panel_name, a.run_date, a.analysis_priority,
               f.result_id, f.variant_id, f.gene_symbol, f.variant_hgvs,
               f.clinvar_accession, f.clinvar_germline_classification, f.ensembl_variant_id,
               target.variant_id AS target_variant_id,
               target.gene_symbol AS target_gene_symbol,
               target.variant_hgvs AS target_hgvs
        FROM v_family_tests AS t
        LEFT JOIN analyses AS a ON a.analysis_id = t.analysis_id
        LEFT JOIN test_panels AS p ON p.panel_code = a.requested_panel_code
        LEFT JOIN v_variant_findings AS f ON f.analysis_id = t.analysis_id
        LEFT JOIN variants AS target ON target.variant_id = a.target_variant_id
        WHERE t.family_id = %s
    """, (family_id,))


def gene_record(symbol):
    return read_one("SELECT * FROM genes WHERE gene_symbol = %s", (symbol,))


def panels_for_gene(symbol):
    return read_rows("""
        SELECT p.panel_code, p.panel_name
        FROM panel_genes AS pg JOIN test_panels AS p ON p.panel_code = pg.panel_code
        WHERE pg.gene_symbol = %s ORDER BY p.panel_name
    """, (symbol,))


def panel_gene_counts(panel_code):
    return read_rows("""
        SELECT * FROM v_panel_gene_statistics WHERE panel_code = %s
        ORDER BY pathogenic_or_likely_pathogenic_patients DESC, gene_symbol
    """, (panel_code,))


def panel_outcome_counts(panel_code):
    # COUNT(DISTINCT ...) counts a patient once in each outcome shown.
    return read_one("""
        SELECT COUNT(DISTINCT s.patient_id) AS tested_patients,
               COUNT(DISTINCT CASE WHEN a.analysis_outcome = 'family_variant_not_detected'
                                   THEN s.patient_id END) AS family_negative,
               COUNT(DISTINCT CASE WHEN a.analysis_outcome = 'no_reportable_variant'
                                   THEN s.patient_id END) AS panel_negative
        FROM analyses AS a JOIN samples AS s ON s.sample_id = a.sample_id
        WHERE a.requested_panel_code = %s AND a.analysis_status = 'completed'
    """, (panel_code,))


def variant_record(variant_id):
    return read_one("""
        SELECT v.*, g.gene_name, ranks.variant_rank, COALESCE(ranks.patient_count, 0) AS patient_count
        FROM variants AS v JOIN genes AS g ON g.gene_symbol = v.gene_symbol
        LEFT JOIN v_variant_rankings AS ranks ON ranks.variant_id = v.variant_id
        WHERE v.variant_id = %s
    """, (variant_id,))


def top_variants(symbol):
    return read_rows("""
        SELECT * FROM v_variant_rankings WHERE gene_symbol = %s
        ORDER BY variant_rank LIMIT 10
    """, (symbol,))


def sample_location(sample_id):
    return read_one("SELECT * FROM v_sample_storage WHERE sample_id = %s", (sample_id,))
