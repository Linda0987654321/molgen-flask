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
        # Return column-name dictionaries so the templates can read fields by name.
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


# Both searches read recorded findings and add patient, variant and test details.
FINDINGS_SQL = """
    SELECT r.result_id, p.patient_id, p.first_name, p.last_name, p.birth_date, p.family_id,
           a.analysis_id, tp.panel_code AS requested_panel_code, tp.panel_name,
           a.analysis_type, v.variant_id, v.gene_symbol, v.variant_hgvs, v.clinvar_accession,
           v.clinvar_germline_classification, v.ensembl_variant_id, s.sample_id
    FROM results AS r
    JOIN variants AS v ON v.variant_id = r.variant_id
    JOIN analyses AS a ON a.analysis_id = r.analysis_id
    JOIN samples AS s ON s.sample_id = a.sample_id
    JOIN patients AS p ON p.patient_id = s.patient_id
    LEFT JOIN analyses AS index_test ON index_test.analysis_id = a.index_analysis_id
    JOIN test_panels AS tp ON tp.panel_code = COALESCE(a.requested_panel_code, index_test.requested_panel_code)
"""


def gene_findings(symbol):
    return read_rows(FINDINGS_SQL + " WHERE v.gene_symbol = %s", (symbol,))


def hgvs_findings(hgvs):
    return read_rows(FINDINGS_SQL + " WHERE UPPER(v.variant_hgvs) = UPPER(%s)", (hgvs,))


def targeted_negative_findings(*, symbol=None, hgvs=None):
    # Only a documented target supports a negative result for a specific variant.
    if hgvs is not None:
        match, value = "UPPER(v.variant_hgvs) = UPPER(%s)", hgvs
    else:
        match, value = "v.gene_symbol = %s", symbol
    return read_rows(f"""
        SELECT p.family_id, p.patient_id, p.first_name, p.last_name, p.birth_date,
               s.sample_id, a.analysis_id, tp.panel_code AS requested_panel_code, tp.panel_name,
               a.analysis_type, a.analysis_outcome, a.run_date, a.analysis_priority,
               family_variant.gene_symbol AS familial_gene_symbol,
               family_variant.variant_hgvs AS familial_variant_hgvs,
               NULL AS result_id, NULL AS variant_id, NULL AS gene_symbol, NULL AS variant_hgvs,
               NULL AS clinvar_accession, NULL AS clinvar_germline_classification,
               NULL AS ensembl_variant_id,
               v.variant_id AS target_variant_id, v.gene_symbol AS target_gene_symbol,
               v.variant_hgvs AS target_hgvs
        FROM analyses AS a
        JOIN samples AS s ON s.sample_id = a.sample_id
        JOIN patients AS p ON p.patient_id = s.patient_id
        JOIN families AS family ON family.family_id = p.family_id
        LEFT JOIN variants AS family_variant ON family_variant.variant_id = family.familial_variant_id
        LEFT JOIN analyses AS index_test ON index_test.analysis_id = a.index_analysis_id
        JOIN test_panels AS tp ON tp.panel_code = COALESCE(a.requested_panel_code, index_test.requested_panel_code)
        JOIN variants AS v ON v.variant_id = a.target_variant_id
        WHERE a.analysis_status = 'completed'
          AND a.analysis_outcome = 'family_variant_not_detected'
          AND {match}
    """, (value,))

def gene_panel_tests_without_finding(symbol):
    # A panel lists covered genes; the data does not establish an exact negative
    # at every possible coding position or variant in those genes.
    return read_rows("""
        SELECT a.analysis_id, a.run_date, a.analysis_priority, a.analysis_type,
               a.requested_panel_code, tp.panel_name,
               s.sample_id, p.patient_id, p.family_id, p.first_name, p.last_name, p.birth_date,
               CASE WHEN a.analysis_outcome = 'inconclusive' THEN 'inconclusive'
                    ELSE 'no_gene_finding' END AS analysis_outcome,
               NULL AS result_id, NULL AS variant_id, pg.gene_symbol, NULL AS variant_hgvs,
               NULL AS clinvar_accession, NULL AS clinvar_germline_classification,
               NULL AS ensembl_variant_id
        FROM analyses AS a
        JOIN test_panels AS tp ON tp.panel_code = a.requested_panel_code
        JOIN panel_genes AS pg ON pg.panel_code = tp.panel_code
        JOIN samples AS s ON s.sample_id = a.sample_id
        JOIN patients AS p ON p.patient_id = s.patient_id
        WHERE a.analysis_type = 'NGS' AND a.analysis_status = 'completed'
          AND pg.gene_symbol = %s
          AND NOT EXISTS (
              SELECT 1
              FROM results AS r
              JOIN variants AS v ON v.variant_id = r.variant_id
              WHERE r.analysis_id = a.analysis_id AND v.gene_symbol = pg.gene_symbol
          )
    """, (symbol,))


def family_record(family_id):
    return read_one("""
        SELECT f.family_id, v.variant_id, v.gene_symbol, v.variant_hgvs
        FROM families AS f LEFT JOIN variants AS v ON v.variant_id = f.familial_variant_id
        WHERE f.family_id = %s
    """, (family_id,))


def family_findings(family_id):
    # Start from family members. A test with no finding remains a result row.
    return read_rows("""
        SELECT family.family_id, p.patient_id, p.first_name, p.last_name, p.birth_date,
               s.sample_id, a.analysis_id, tp.panel_code AS requested_panel_code, tp.panel_name,
               a.analysis_type, a.analysis_outcome, a.run_date, a.analysis_priority,
               family_variant.gene_symbol AS familial_gene_symbol,
               family_variant.variant_hgvs AS familial_variant_hgvs,
               r.result_id, v.variant_id, v.gene_symbol, v.variant_hgvs,
               v.clinvar_accession, v.clinvar_germline_classification, v.ensembl_variant_id,
               target.variant_id AS target_variant_id, target.gene_symbol AS target_gene_symbol,
               target.variant_hgvs AS target_hgvs
        FROM families AS family
        JOIN patients AS p ON p.family_id = family.family_id
        LEFT JOIN samples AS s ON s.patient_id = p.patient_id
        LEFT JOIN analyses AS a ON a.sample_id = s.sample_id
        LEFT JOIN analyses AS index_test ON index_test.analysis_id = a.index_analysis_id
        LEFT JOIN test_panels AS tp ON tp.panel_code = COALESCE(a.requested_panel_code, index_test.requested_panel_code)
        LEFT JOIN variants AS family_variant ON family_variant.variant_id = family.familial_variant_id
        LEFT JOIN results AS r ON r.analysis_id = a.analysis_id
        LEFT JOIN variants AS v ON v.variant_id = r.variant_id
        LEFT JOIN variants AS target ON target.variant_id = a.target_variant_id
        WHERE family.family_id = %s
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
    # Keep genes with zero findings and count each patient once per classification.
    return read_rows(f"""
        WITH findings AS ({FINDINGS_SQL})
        SELECT pg.panel_code, pg.gene_symbol,
               COUNT(DISTINCT CASE WHEN f.clinvar_germline_classification = 'Pathogenic or likely pathogenic'
                                   THEN f.patient_id END) AS pathogenic_or_likely_pathogenic_patients,
               COUNT(DISTINCT CASE WHEN f.clinvar_germline_classification = 'Uncertain significance'
                                   THEN f.patient_id END) AS uncertain_significance_patients
        FROM panel_genes AS pg
        LEFT JOIN findings AS f
            ON f.requested_panel_code = pg.panel_code AND f.gene_symbol = pg.gene_symbol
        WHERE pg.panel_code = %s
        GROUP BY pg.panel_code, pg.gene_symbol
        ORDER BY pathogenic_or_likely_pathogenic_patients DESC, pg.gene_symbol
    """, (panel_code,))


# These named query steps exist only while the SQL statement executes.
RANKED_VARIANTS_SQL = """
    WITH variant_counts AS (
        SELECT r.variant_id, COUNT(DISTINCT s.patient_id) AS patient_count
        FROM results AS r
        JOIN analyses AS a ON a.analysis_id = r.analysis_id
        JOIN samples AS s ON s.sample_id = a.sample_id
        GROUP BY r.variant_id
    ),
    ranked_variants AS (
        SELECT v.variant_id, v.gene_symbol, v.variant_hgvs, v.clinvar_accession,
               v.clinvar_germline_classification, counts.patient_count,
               ROW_NUMBER() OVER (
                   PARTITION BY v.gene_symbol ORDER BY counts.patient_count DESC, v.variant_id
               ) AS variant_rank
        FROM variant_counts AS counts
        JOIN variants AS v ON v.variant_id = counts.variant_id
    )
"""


def variant_record(variant_id):
    return _variant_record("v.variant_id", variant_id)


def variant_record_by_hgvs(hgvs):
    return _variant_record("v.variant_hgvs", hgvs)


def _variant_record(column, value):
    # The callers choose a fixed column. The lookup value stays a SQL parameter.
    return read_one(RANKED_VARIANTS_SQL + f"""
        SELECT v.*, g.gene_name, ranks.variant_rank, COALESCE(ranks.patient_count, 0) AS patient_count,
               (SELECT COUNT(*) FROM ranked_variants AS peers WHERE peers.gene_symbol = v.gene_symbol)
                   AS ranked_count
        FROM variants AS v JOIN genes AS g ON g.gene_symbol = v.gene_symbol
        LEFT JOIN ranked_variants AS ranks ON ranks.variant_id = v.variant_id
        WHERE {column} = %s
    """, (value,))


def top_variants(symbol):
    return read_rows(RANKED_VARIANTS_SQL + """
        SELECT * FROM ranked_variants WHERE gene_symbol = %s
        ORDER BY variant_rank LIMIT 10
    """, (symbol,))

def sample_location(sample_id):
    return read_one("""
        SELECT s.sample_id, p.first_name, p.last_name, p.birth_date,
               st.freezer_number, st.rack_number, st.box_number, st.position_number
        FROM samples AS s
        JOIN patients AS p ON p.patient_id = s.patient_id
        JOIN storages AS st ON st.storage_id = s.storage_id
        WHERE s.sample_id = %s
    """, (sample_id,))
