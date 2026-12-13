-- MolGen teaching database rebuild for MySQL 8.0.16 or newer.
-- Run once to create the separate v3 schema. The earlier demo uses its own schema.
-- In Workbench enable Query > Stop Script Execution On Errors before running the full script.
-- People, family relationships, analyses and storage locations are fictional.
-- Every seeded sample has a completed analysis. The frequencies are constructed demo data.
-- Public variant records are reference examples; the fixtures are for teaching.

CREATE DATABASE genetics_lab_demo_v3 CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE genetics_lab_demo_v3;

-- A requested test panel describes what was ordered. The label can name a syndrome.
CREATE TABLE test_panels (
    panel_code VARCHAR(20) PRIMARY KEY,
    panel_name VARCHAR(120) NOT NULL UNIQUE
) ENGINE=InnoDB;

CREATE TABLE genes (
    gene_symbol VARCHAR(32) PRIMARY KEY,
    gene_name VARCHAR(160) NOT NULL
) ENGINE=InnoDB;

CREATE TABLE panel_genes (
    panel_code VARCHAR(20) NOT NULL,
    gene_symbol VARCHAR(32) NOT NULL,
    PRIMARY KEY (panel_code, gene_symbol),
    FOREIGN KEY (panel_code) REFERENCES test_panels(panel_code),
    FOREIGN KEY (gene_symbol) REFERENCES genes(gene_symbol)
) ENGINE=InnoDB;

-- Record a public variant once and link to it from any number of findings.
-- The full HGVS can be parsed for numeric coding position searches in the web app.
CREATE TABLE variants (
    variant_id INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    gene_symbol VARCHAR(32) NOT NULL,
    transcript_accession VARCHAR(32) COLLATE utf8mb4_0900_as_cs NOT NULL,
    coding_hgvs VARCHAR(200) COLLATE utf8mb4_0900_as_cs NOT NULL,
    variant_hgvs VARCHAR(255) COLLATE utf8mb4_0900_as_cs
        GENERATED ALWAYS AS (CONCAT(transcript_accession, ':', coding_hgvs)) STORED,
    clinvar_accession VARCHAR(20) NOT NULL UNIQUE,
    clinvar_germline_classification VARCHAR(45) NOT NULL,
    ensembl_variant_id VARCHAR(32),
    CHECK (clinvar_germline_classification IN (
        'Pathogenic or likely pathogenic', 'Uncertain significance'
    )),
    UNIQUE (variant_hgvs),
    INDEX (gene_symbol),
    FOREIGN KEY (gene_symbol) REFERENCES genes(gene_symbol)
) ENGINE=InnoDB;

-- family_id is the identifier displayed by the app, including for a one-person family.
-- A family can be registered before its familial variant is known.
CREATE TABLE families (
    family_id INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    familial_variant_id INT UNSIGNED,
    UNIQUE (family_id, familial_variant_id),
    FOREIGN KEY (familial_variant_id) REFERENCES variants(variant_id)
) ENGINE=InnoDB;

CREATE TABLE patients (
    patient_id INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    family_id INT UNSIGNED NOT NULL,
    first_name VARCHAR(50) NOT NULL,
    last_name VARCHAR(50) NOT NULL,
    birth_date DATE NOT NULL,
    sex VARCHAR(20) NOT NULL,
    street VARCHAR(100),
    street_number VARCHAR(20),
    city VARCHAR(100),
    email VARCHAR(100),
    phone VARCHAR(30),
    INDEX (last_name, first_name),
    UNIQUE (patient_id, family_id),
    FOREIGN KEY (family_id) REFERENCES families(family_id)
) ENGINE=InnoDB;

CREATE TABLE senders (
    sender_id INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    first_name VARCHAR(50) NOT NULL,
    last_name VARCHAR(50) NOT NULL,
    institution VARCHAR(150) NOT NULL,
    email VARCHAR(100)
) ENGINE=InnoDB;

CREATE TABLE geneticists (
    geneticist_id INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    first_name VARCHAR(50) NOT NULL,
    last_name VARCHAR(50) NOT NULL,
    email VARCHAR(100),
    phone VARCHAR(30)
) ENGINE=InnoDB;

CREATE TABLE storages (
    storage_id INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    freezer_number VARCHAR(20) NOT NULL,
    rack_number VARCHAR(20) NOT NULL,
    box_number VARCHAR(20) NOT NULL,
    position_number VARCHAR(20) NOT NULL,
    UNIQUE (freezer_number, rack_number, box_number, position_number)
) ENGINE=InnoDB;

-- A patient can have multiple specimens. Each specimen has its own storage location.
CREATE TABLE samples (
    sample_id INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    patient_id INT UNSIGNED NOT NULL,
    family_id INT UNSIGNED NOT NULL,
    storage_id INT UNSIGNED NOT NULL UNIQUE,
    sender_id INT UNSIGNED NOT NULL,
    sample_type ENUM('EDTA blood', 'Saliva', 'Buccal swab') NOT NULL,
    sampling_date DATE NOT NULL,
    entry_date DATE NOT NULL,
    CHECK (entry_date >= sampling_date),
    UNIQUE (sample_id, family_id),
    FOREIGN KEY (patient_id, family_id) REFERENCES patients(patient_id, family_id),
    FOREIGN KEY (storage_id) REFERENCES storages(storage_id),
    FOREIGN KEY (sender_id) REFERENCES senders(sender_id)
) ENGINE=InnoDB;

CREATE TABLE instruments (
    instrument_id TINYINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    instrument_name VARCHAR(80) NOT NULL UNIQUE,
    analysis_type ENUM('NGS', 'Sanger') NOT NULL,
    UNIQUE (instrument_id, analysis_type)
) ENGINE=InnoDB;

-- Keep the test outcome even when a completed analysis has no variant finding.
-- Preserve which variant was targeted when a relative had a family-specific test.
CREATE TABLE analyses (
    analysis_id INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    sample_id INT UNSIGNED NOT NULL,
    family_id INT UNSIGNED NOT NULL,
    analysis_type ENUM('NGS', 'Sanger') NOT NULL,
    requested_panel_code VARCHAR(20),
    index_analysis_id INT UNSIGNED,
    -- Every NGS record occupies its family's one NGS slot. Sanger points to that slot.
    ngs_family_id INT UNSIGNED GENERATED ALWAYS AS (IF(analysis_type = 'NGS', family_id, NULL)) STORED,
    UNIQUE (ngs_family_id),
    UNIQUE (ngs_family_id, analysis_id),
    target_variant_id INT UNSIGNED,
    analysis_priority ENUM('standard', 'urgent'),
    analysis_status ENUM('requested', 'extracted', 'in progress', 'completed', 'cancelled') NOT NULL,
    analysis_outcome ENUM(
        'pending', 'variant_detected', 'family_variant_not_detected',
        'no_reportable_variant', 'inconclusive'
    ) NOT NULL DEFAULT 'pending',
    instrument_id TINYINT UNSIGNED,
    run_date DATE,
    CHECK (
        (analysis_status = 'completed' AND run_date IS NOT NULL
         AND instrument_id IS NOT NULL AND analysis_outcome <> 'pending')
        OR (analysis_status <> 'completed' AND analysis_outcome = 'pending')
    ),
    CHECK (analysis_outcome <> 'family_variant_not_detected' OR target_variant_id IS NOT NULL),
    CHECK (analysis_outcome <> 'no_reportable_variant' OR target_variant_id IS NULL),
    CHECK (
        (analysis_type = 'NGS' AND requested_panel_code IS NOT NULL
         AND target_variant_id IS NULL AND index_analysis_id IS NULL)
        OR (analysis_type = 'Sanger' AND requested_panel_code IS NULL
            AND target_variant_id IS NOT NULL AND index_analysis_id IS NOT NULL)
    ),
    FOREIGN KEY (sample_id, family_id) REFERENCES samples(sample_id, family_id),
    FOREIGN KEY (family_id, target_variant_id) REFERENCES families(family_id, familial_variant_id),
    FOREIGN KEY (family_id, index_analysis_id) REFERENCES analyses(ngs_family_id, analysis_id),
    FOREIGN KEY (requested_panel_code) REFERENCES test_panels(panel_code),
    FOREIGN KEY (target_variant_id) REFERENCES variants(variant_id),
    FOREIGN KEY (instrument_id, analysis_type) REFERENCES instruments(instrument_id, analysis_type)
) ENGINE=InnoDB;

CREATE TABLE reports (
    report_id INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    analysis_id INT UNSIGNED NOT NULL UNIQUE,
    report_status ENUM('draft', 'in review', 'signed') NOT NULL,
    interpreting_geneticist_id INT UNSIGNED,
    approving_geneticist_id INT UNSIGNED,
    report_date DATE,
    report_comment TEXT,
    CHECK (report_status <> 'signed' OR (
        report_date IS NOT NULL AND interpreting_geneticist_id IS NOT NULL
        AND approving_geneticist_id IS NOT NULL
    )),
    FOREIGN KEY (analysis_id) REFERENCES analyses(analysis_id),
    FOREIGN KEY (interpreting_geneticist_id) REFERENCES geneticists(geneticist_id),
    FOREIGN KEY (approving_geneticist_id) REFERENCES geneticists(geneticist_id)
) ENGINE=InnoDB;

CREATE TABLE results (
    result_id INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    analysis_id INT UNSIGNED NOT NULL,
    variant_id INT UNSIGNED NOT NULL,
    UNIQUE (analysis_id, variant_id),
    FOREIGN KEY (analysis_id) REFERENCES analyses(analysis_id),
    FOREIGN KEY (variant_id) REFERENCES variants(variant_id)
) ENGINE=InnoDB;


-- The original NGS panel supplies the syndrome context for its Sanger follow-ups.
CREATE VIEW v_test_context AS
SELECT a.analysis_id, a.sample_id, a.family_id, a.analysis_type, a.analysis_outcome,
       a.target_variant_id, a.run_date, a.analysis_priority,
       COALESCE(a.requested_panel_code, idx.requested_panel_code) AS syndrome_code,
       tp.panel_name AS syndrome_name
FROM analyses AS a
LEFT JOIN analyses AS idx ON idx.analysis_id = a.index_analysis_id
JOIN test_panels AS tp
    ON tp.panel_code = COALESCE(a.requested_panel_code, idx.requested_panel_code);

-- One row per recorded finding. requested_panel_code here is the inherited search context.
CREATE VIEW v_variant_findings AS
SELECT r.result_id, p.patient_id, p.first_name, p.last_name, p.birth_date, p.family_id,
       a.analysis_id, a.syndrome_code AS requested_panel_code, a.syndrome_name AS panel_name,
       a.analysis_type, v.variant_id, v.gene_symbol, v.variant_hgvs, v.clinvar_accession,
       v.clinvar_germline_classification, v.ensembl_variant_id, s.sample_id
FROM results AS r
JOIN variants AS v ON v.variant_id = r.variant_id
JOIN v_test_context AS a ON a.analysis_id = r.analysis_id
JOIN samples AS s ON s.sample_id = a.sample_id
JOIN patients AS p ON p.patient_id = s.patient_id;

-- Look up the exact specimen for a storage export, including its patient identifiers.
CREATE VIEW v_sample_storage AS
SELECT s.sample_id, p.first_name, p.last_name, p.birth_date,
       st.freezer_number, st.rack_number, st.box_number, st.position_number
FROM samples AS s
JOIN patients AS p ON p.patient_id = s.patient_id
JOIN storages AS st ON st.storage_id = s.storage_id;

-- Start from family members so negative analyses can appear in the same result table.
CREATE VIEW v_family_tests AS
SELECT f.family_id, p.patient_id, p.first_name, p.last_name, p.birth_date,
       s.sample_id, a.analysis_id, a.syndrome_code AS requested_panel_code,
       a.syndrome_name AS panel_name, a.analysis_type, a.analysis_outcome,
       v.gene_symbol AS familial_gene_symbol, v.variant_hgvs AS familial_variant_hgvs
FROM families AS f
JOIN patients AS p ON p.family_id = f.family_id
LEFT JOIN samples AS s ON s.patient_id = p.patient_id
LEFT JOIN v_test_context AS a ON a.sample_id = s.sample_id
LEFT JOIN variants AS v ON v.variant_id = f.familial_variant_id;

-- Count a person once per variant, even when repeat analyses exist.
CREATE VIEW v_variant_patient_counts AS
SELECT variant_id, gene_symbol, variant_hgvs, COUNT(DISTINCT patient_id) AS patient_count
FROM v_variant_findings
GROUP BY variant_id, gene_symbol, variant_hgvs;

-- Rank variants by the number of distinct patients. Use variant_id to break count ties.
CREATE VIEW v_variant_rankings AS
SELECT v.variant_id, v.gene_symbol, v.variant_hgvs, v.clinvar_accession,
       v.clinvar_germline_classification, counts.patient_count,
       ROW_NUMBER() OVER (
           PARTITION BY v.gene_symbol
           ORDER BY counts.patient_count DESC, v.variant_id
       ) AS variant_rank
FROM v_variant_patient_counts AS counts
JOIN variants AS v ON v.variant_id = counts.variant_id;

-- The panel's full gene list is visible even when a gene has zero demo findings.
-- Count each person at most once per gene and classification group.
CREATE VIEW v_panel_gene_statistics AS
SELECT pg.panel_code, pg.gene_symbol,
       COUNT(DISTINCT CASE WHEN f.clinvar_germline_classification = 'Pathogenic or likely pathogenic'
                           THEN f.patient_id END) AS pathogenic_or_likely_pathogenic_patients,
       COUNT(DISTINCT CASE WHEN f.clinvar_germline_classification = 'Uncertain significance'
                           THEN f.patient_id END) AS uncertain_significance_patients
FROM panel_genes AS pg
LEFT JOIN v_variant_findings AS f
    ON f.requested_panel_code = pg.panel_code AND f.gene_symbol = pg.gene_symbol
GROUP BY pg.panel_code, pg.gene_symbol;

-- Reference catalog and fictional fixtures.
START TRANSACTION;

INSERT INTO test_panels (panel_code, panel_name) VALUES
    ('HNPCC', 'Lynch syndrome (HNPCC)'),
    ('BRCA', 'Hereditary breast and ovarian cancer'),
    ('FAP', 'Familial adenomatous polyposis'),
    ('PHTS', 'PTEN hamartoma tumor syndrome'),
    ('LFS', 'Li-Fraumeni syndrome'),
    ('JPS', 'Juvenile polyposis syndrome');

-- Approved gene names from HGNC (https://www.genenames.org/).
INSERT INTO genes (gene_symbol, gene_name) VALUES
    ('MLH1', 'mutL homolog 1'),
    ('MSH2', 'mutS homolog 2'),
    ('MSH6', 'mutS homolog 6'),
    ('PMS2', 'PMS1 homolog 2, mismatch repair system component'),
    ('EPCAM', 'epithelial cell adhesion molecule'),
    ('BRCA1', 'BRCA1 DNA repair associated'),
    ('BRCA2', 'BRCA2 DNA repair associated'),
    ('APC', 'APC regulator of WNT signaling pathway'),
    ('PTEN', 'phosphatase and tensin homolog'),
    ('TP53', 'tumor protein p53'),
    ('BMPR1A', 'bone morphogenetic protein receptor type 1A'),
    ('SMAD4', 'SMAD family member 4');

INSERT INTO panel_genes (panel_code, gene_symbol) VALUES
    ('HNPCC','MLH1'), ('HNPCC','MSH2'), ('HNPCC','MSH6'), ('HNPCC','PMS2'), ('HNPCC','EPCAM'),
    ('BRCA','BRCA1'), ('BRCA','BRCA2'), ('FAP','APC'), ('PHTS','PTEN'), ('LFS','TP53'),
    ('JPS','BMPR1A'), ('JPS','SMAD4');

-- ClinVar: https://www.ncbi.nlm.nih.gov/clinvar/variation/<VCV accession>/
-- Ensembl: https://www.ensembl.org/Homo_sapiens/Variation/Explore?v=<ensembl_variant_id>
-- The rsIDs in the Ensembl column were confirmed through Ensembl's variation API
-- by ClinVar accession synonym or by HGVS with Variant Recoder.
-- NULL indicates that no single mapping was confirmed.
-- The linked ClinVar record provides the public classification and review status.
INSERT INTO variants
    (variant_id, gene_symbol, transcript_accession, coding_hgvs,
     clinvar_accession, clinvar_germline_classification, ensembl_variant_id)
VALUES
    ( 1, 'MLH1', 'NM_000249.4', 'c.676C>T', 'VCV000017087', 'Pathogenic or likely pathogenic', 'rs63751615'),
    ( 2, 'MLH1', 'NM_000249.4', 'c.67G>T', 'VCV000090331', 'Pathogenic or likely pathogenic', 'rs63750823'),
    ( 3, 'MLH1', 'NM_000249.4', 'c.116+1G>A', 'VCV000089656', 'Pathogenic or likely pathogenic', 'rs267607709'),
    ( 4, 'MLH1', 'NM_000249.4', 'c.350C>T', 'VCV000017094', 'Pathogenic or likely pathogenic', 'rs63750781'),
    ( 5, 'MLH1', 'NM_000249.4', 'c.453+1G>T', 'VCV000090223', 'Pathogenic or likely pathogenic', 'rs267607750'),
    ( 6, 'MLH1', 'NM_000249.4', 'c.677G>T', 'VCV000090319', 'Pathogenic or likely pathogenic', 'rs63751711'),
    ( 7, 'MLH1', 'NM_000249.4', 'c.793C>A', 'VCV000090380', 'Pathogenic or likely pathogenic', 'rs63751194'),
    ( 8, 'MLH1', 'NM_000249.4', 'c.1667+1G>A', 'VCV000455398', 'Pathogenic or likely pathogenic', 'rs1434898623'),
    ( 9, 'MLH1', 'NM_000249.4', 'c.1975C>T', 'VCV000089962', 'Pathogenic or likely pathogenic', 'rs63751310'),
    (10, 'MLH1', 'NM_000249.4', 'c.1989+1G>A', 'VCV000089973', 'Pathogenic or likely pathogenic', 'rs267607879'),
    (11, 'MLH1', 'NM_000249.4', 'c.2093C>G', 'VCV000090040', 'Pathogenic or likely pathogenic', 'rs587778975'),
    (12, 'MLH1', 'NM_000249.4', 'c.2103+1G>A', 'VCV000090044', 'Pathogenic or likely pathogenic', 'rs267607888'),
    (13, 'MSH2', 'NM_000251.3', 'c.942+3A>T', 'VCV000036580', 'Pathogenic or likely pathogenic', 'rs193922376'),
    (14, 'MSH2', 'NM_000251.3', 'c.1216C>T', 'VCV000001755', 'Pathogenic or likely pathogenic', 'rs63751108'),
    (15, 'MSH2', 'NM_000251.3', 'c.1861C>T', 'VCV000090804', 'Pathogenic or likely pathogenic', 'rs63750508'),
    (16, 'MSH6', 'NM_000179.3', 'c.3261dup', 'VCV000089364', 'Pathogenic or likely pathogenic', 'rs267608078'),
    (17, 'MSH6', 'NM_000179.3', 'c.3959_3962del', 'VCV000089488', 'Pathogenic or likely pathogenic', 'rs267608120'),
    (18, 'MSH6', 'NM_000179.3', 'c.2230dup', 'VCV000183739', 'Pathogenic or likely pathogenic', 'rs786201050'),
    (19, 'PMS2', 'NM_000535.7', 'c.1831dup', 'VCV000091317', 'Pathogenic or likely pathogenic', 'rs63750250'),
    (20, 'PMS2', 'NM_000535.7', 'c.736_741delinsTGTGTGTGAAG', 'VCV000091366', 'Pathogenic or likely pathogenic', 'rs267608150'),
    (21, 'BRCA1', 'NM_007294.4', 'c.68_69del', 'VCV000017662', 'Pathogenic or likely pathogenic', 'rs80357914'),
    (22, 'BRCA1', 'NM_007294.4', 'c.181T>G', 'VCV000017661', 'Pathogenic or likely pathogenic', 'rs28897672'),
    (23, 'BRCA1', 'NM_007294.4', 'c.3756_3759del', 'VCV000017673', 'Pathogenic or likely pathogenic', 'rs80357868'),
    (24, 'BRCA1', 'NM_007294.4', 'c.5266dup', 'VCV000017677', 'Pathogenic or likely pathogenic', 'rs80357906'),
    (25, 'BRCA2', 'NM_000059.4', 'c.2808_2811del', 'VCV000009322', 'Pathogenic or likely pathogenic', 'rs80359351'),
    (26, 'BRCA2', 'NM_000059.4', 'c.5946del', 'VCV000009325', 'Pathogenic or likely pathogenic', 'rs80359550'),
    (27, 'BRCA2', 'NM_000059.4', 'c.3847_3848del', 'VCV000037859', 'Pathogenic or likely pathogenic', 'rs80359405'),
    (28, 'BRCA1', 'NM_007294.4', 'c.465A>C', 'VCV000219804', 'Uncertain significance', 'rs864622260'),
    (29, 'APC', 'NM_000038.6', 'c.3927_3931del', 'VCV000000816', 'Pathogenic or likely pathogenic', 'rs121913224'),
    (30, 'APC', 'NM_000038.6', 'c.3183_3187del', 'VCV000088913', 'Pathogenic or likely pathogenic', 'rs587779352'),
    (31, 'PTEN', 'NM_000314.8', 'c.388C>T', 'VCV000007819', 'Pathogenic or likely pathogenic', 'rs121909224'),
    (32, 'PTEN', 'NM_000314.8', 'c.697C>T', 'VCV000007813', 'Pathogenic or likely pathogenic', 'rs121909219'),
    (33, 'TP53', 'NM_000546.6', 'c.743G>A', 'VCV000012356', 'Pathogenic or likely pathogenic', 'rs11540652'),
    (34, 'TP53', 'NM_000546.6', 'c.524G>A', 'VCV000012374', 'Pathogenic or likely pathogenic', 'rs28934578'),
    (35, 'TP53', 'NM_000546.6', 'c.818G>T', 'VCV000376655', 'Pathogenic or likely pathogenic', 'rs28934576'),
    (36, 'BMPR1A', 'NM_004329.3', 'c.674del', 'VCV000572096', 'Pathogenic or likely pathogenic', 'rs1564722014'),
    (37, 'BMPR1A', 'NM_004329.3', 'c.949_952del', 'VCV000411642', 'Pathogenic or likely pathogenic', 'rs1060503409'),
    (38, 'SMAD4', 'NM_005359.6', 'c.1245_1248del', 'VCV000142253', 'Pathogenic or likely pathogenic', 'rs80338965'),
    (39, 'SMAD4', 'NM_005359.6', 'c.1333C>T', 'VCV000024850', 'Pathogenic or likely pathogenic', 'rs377767360');

INSERT INTO senders (sender_id, first_name, last_name, institution, email) VALUES
    (1, 'Nora', 'Testfeld', 'Fictional Linden Genetics Clinic', 'linden@example.invalid'),
    (2, 'Jonas', 'Musterweg', 'Fictional Birken Medical Center', 'birken@example.invalid');

INSERT INTO geneticists (geneticist_id, first_name, last_name, email) VALUES
    (1, 'Lea', 'Demofeld', 'lea@example.invalid'),
    (2, 'Noah', 'Demoweg', 'noah@example.invalid');

INSERT INTO instruments (instrument_id, instrument_name, analysis_type) VALUES
    (1, 'Illumina MiSeq', 'NGS'),
    (2, 'Illumina NextSeq 550', 'NGS'),
    (3, 'Applied Biosystems SeqStudio', 'Sanger');

-- Fixed family IDs make the demo examples repeatable.
-- In each fictional family, all detected findings below share its one target.
CREATE TEMPORARY TABLE demo_family_seed (
    family_id INT UNSIGNED PRIMARY KEY,
    surname VARCHAR(50) NOT NULL,
    panel_code VARCHAR(20) NOT NULL,
    variant_id INT UNSIGNED NOT NULL,
    member_count TINYINT UNSIGNED NOT NULL,
    carrier_count TINYINT UNSIGNED NOT NULL
);

INSERT INTO demo_family_seed VALUES
    ( 1, 'Lindenfels', 'HNPCC', 1, 5, 3),
    ( 2, 'Birkenrain', 'HNPCC', 1, 4, 3),
    ( 3, 'Gartenried', 'BRCA', 21, 5, 3),
    ( 4, 'Auenbrunn', 'HNPCC', 1, 4, 2),
    ( 5, 'Sonnenried', 'HNPCC', 13, 5, 3),
    ( 6, 'Nebelacker', 'HNPCC', 13, 4, 2),
    ( 7, 'Falkenrain', 'HNPCC', 16, 5, 3),
    ( 8, 'Rosenquell', 'FAP', 29, 5, 3),
    ( 9, 'Kieselwald', 'BRCA', 21, 4, 2),
    (10, 'Wiesenbrunn', 'HNPCC', 4, 4, 3),
    (11, 'Alpenbach', 'HNPCC', 1, 4, 1),
    (12, 'Bergfeld', 'HNPCC', 2, 5, 3),
    (13, 'Buchenrain', 'HNPCC', 3, 6, 2),
    (14, 'Dahlengrund', 'HNPCC', 4, 4, 2),
    (15, 'Eichenquell', 'HNPCC', 5, 5, 1),
    (16, 'Erlenried', 'HNPCC', 6, 6, 3),
    (17, 'Felsenbach', 'HNPCC', 7, 4, 3),
    (18, 'Finkenfeld', 'HNPCC', 8, 5, 2),
    (19, 'Gartenrain', 'HNPCC', 9, 6, 1),
    (20, 'Goldgrund', 'HNPCC', 10, 4, 1),
    (21, 'Haselquell', 'HNPCC', 11, 5, 3),
    (22, 'Heckenried', 'HNPCC', 12, 6, 2),
    (23, 'Hohenbach', 'HNPCC', 13, 4, 2),
    (24, 'Lerchenfeld', 'HNPCC', 14, 5, 1),
    (25, 'Lindenrain', 'HNPCC', 15, 6, 3),
    (26, 'Moosgrund', 'HNPCC', 16, 4, 3),
    (27, 'Morgenquell', 'HNPCC', 17, 5, 2),
    (28, 'Nebelried', 'HNPCC', 18, 6, 1),
    (29, 'Rosenbach', 'HNPCC', 19, 4, 1),
    (30, 'Seidenfeld', 'HNPCC', 20, 5, 3),
    (31, 'Silberrain', 'BRCA', 21, 6, 2),
    (32, 'Sonnengrund', 'BRCA', 22, 4, 2),
    (33, 'Tannenquell', 'BRCA', 23, 5, 1),
    (34, 'Weidenried', 'BRCA', 24, 6, 3),
    (35, 'Wiesenbach', 'BRCA', 25, 4, 3),
    (36, 'Winterfeld', 'BRCA', 26, 5, 2),
    (37, 'Alpengrund', 'BRCA', 27, 6, 1),
    (38, 'Buchenried', 'FAP', 29, 5, 3),
    (39, 'Dahlenbach', 'FAP', 30, 6, 2),
    (40, 'Eichenfeld', 'PHTS', 31, 4, 2),
    (41, 'Erlenrain', 'PHTS', 32, 5, 1),
    (42, 'Felsengrund', 'LFS', 33, 6, 3),
    (43, 'Finkenquell', 'LFS', 34, 4, 3),
    (44, 'Gartenried', 'LFS', 35, 5, 2),
    (45, 'Goldbach', 'JPS', 36, 6, 1),
    (46, 'Haselfeld', 'JPS', 37, 4, 1),
    (47, 'Heckenrain', 'JPS', 38, 5, 3),
    (48, 'Hohengrund', 'JPS', 39, 6, 2);

INSERT INTO families (family_id, familial_variant_id)
SELECT family_id, variant_id FROM demo_family_seed ORDER BY family_id;

-- Each patient without a known relative has a family record of their own.
INSERT INTO families (family_id, familial_variant_id) VALUES
    (49, NULL), (50, NULL), (51, NULL), (52, NULL), (53, NULL), (54, NULL), (55, NULL);

CREATE TEMPORARY TABLE demo_roster (
    seed_order INT UNSIGNED PRIMARY KEY,
    family_id INT UNSIGNED NOT NULL,
    first_name VARCHAR(50) NOT NULL,
    last_name VARCHAR(50) NOT NULL,
    birth_date DATE NOT NULL,
    sex VARCHAR(20) NOT NULL,
    panel_code VARCHAR(20) NOT NULL,
    target_variant_id INT UNSIGNED,
    detected_variant_id INT UNSIGNED
);

INSERT INTO demo_roster
SELECT f.family_id * 10 + m.member_no, f.family_id,
       CASE WHEN MOD(f.family_id + m.member_no, 2) = 0
            THEN ELT(MOD(f.family_id * 3 + m.member_no, 8) + 1,
                     'Emilia', 'Mira', 'Clara', 'Lea', 'Nora', 'Alina', 'Eva', 'Lina')
            ELSE ELT(MOD(f.family_id * 3 + m.member_no, 8) + 1,
                     'Lukas', 'Jonas', 'David', 'Mateo', 'Elias', 'Milan', 'Noah', 'Silas')
       END,
       CASE WHEN MOD(f.family_id + m.member_no, 4) = 0
            THEN ELT(MOD(f.family_id + m.member_no * 2, 7) + 1, 'Waldrain',
                     'Felsenau', 'Lerchenfels', 'Weidacker', 'Bergau', 'Seebogen', 'Wiesental')
            ELSE f.surname
       END,
       TIMESTAMPADD(DAY, f.family_id * 63 + m.member_no * 2150, '1948-01-08'),
       IF(MOD(f.family_id + m.member_no, 2) = 0, 'female', 'male'),
       f.panel_code, f.variant_id,
       IF(m.member_no <= f.carrier_count, f.variant_id, NULL)
FROM demo_family_seed AS f
CROSS JOIN (
    SELECT 1 AS member_no UNION ALL SELECT 2 UNION ALL SELECT 3
    UNION ALL SELECT 4 UNION ALL SELECT 5 UNION ALL SELECT 6
) AS m
WHERE m.member_no <= f.member_count;

-- These one-person families show panel negatives and a VUS found on a panel.
-- The VUS is never used as the documented disease-causing target for a family.
INSERT INTO demo_roster VALUES
    (901, 49, 'Anja',  'Moosfeld',   '1984-04-14', 'female', 'BRCA',  NULL, 28),
    (902, 50, 'Milan', 'Seerain',    '1976-08-28', 'male',   'HNPCC', NULL, NULL),
    (903, 51, 'Lina',  'Talacker',   '1991-02-06', 'female', 'FAP',   NULL, NULL),
    (904, 52, 'Silas', 'Holzquell',  '1988-11-12', 'male',   'LFS',   NULL, NULL),
    (905, 53, 'Maja',  'Bergwiesen', '1979-06-19', 'female', 'JPS',   NULL, NULL),
    (906, 54, 'Nina',  'Seebrunnen', '1975-04-13', 'female', 'PHTS',  NULL, NULL),
    (907, 55, 'Luca',  'Tannenfeld', '1986-07-21', 'male',   'HNPCC', NULL, NULL);

-- Assign sequential patient IDs independently of the family ID.
CREATE TEMPORARY TABLE demo_patients AS
SELECT ROW_NUMBER() OVER (ORDER BY seed_order) AS patient_id,
       family_id, first_name, last_name, birth_date, sex,
       panel_code, target_variant_id, detected_variant_id,
       ROW_NUMBER() OVER (PARTITION BY family_id ORDER BY seed_order) AS member_no
FROM demo_roster;

-- Fictional street names and contact details within example Swiss cities.
INSERT INTO patients
    (patient_id, family_id, first_name, last_name, birth_date, sex,
     street, street_number, city, email)
SELECT patient_id, family_id, first_name, last_name, birth_date, sex,
       ELT(MOD(patient_id * 5 + family_id, 7) + 1, 'Musterquai', 'Erlenbogen',
           'Lindensteg', 'Sonnenhalde', 'Kieselrain', 'Buchenwinkel', 'Rosenhaldenweg'),
       1 + MOD(patient_id * 13, 99),
       ELT(MOD(patient_id + family_id, 6) + 1, 'Basel', 'Liestal', 'Aarau',
           'Brugg', 'Olten', 'Solothurn'),
       CONCAT('patient', patient_id, '@example.invalid')
FROM demo_patients ORDER BY patient_id;

-- Alternate between two freezers. Each rack has up to three seeded boxes with twelve
-- specimen positions per box. The full freezer/rack/box/position tuple stays unique.
INSERT INTO storages (storage_id, freezer_number, rack_number, box_number, position_number)
SELECT patient_id,
       CONCAT('FZ-', LPAD(1 + MOD(patient_id - 1, 2), 2, '0')),
       CONCAT('R', LPAD(1 + FLOOR(freezer_slot / 36), 2, '0')),
       CONCAT('BX', LPAD(1 + FLOOR(MOD(freezer_slot, 36) / 12), 2, '0')),
       CONCAT(CHAR(65 + FLOOR(MOD(freezer_slot, 12) / 8)),
              LPAD(1 + MOD(MOD(freezer_slot, 12), 8), 2, '0'))
FROM (SELECT patient_id, FLOOR((patient_id - 1) / 2) AS freezer_slot FROM demo_patients) AS slots;

INSERT INTO samples
    (sample_id, patient_id, family_id, storage_id, sender_id, sample_type, sampling_date, entry_date)
SELECT patient_id, patient_id, family_id, patient_id, 1 + MOD(patient_id, 2),
       CASE WHEN MOD(patient_id, 10) = 0 THEN 'Buccal swab'
            WHEN MOD(patient_id, 4) = 0 THEN 'Saliva'
            ELSE 'EDTA blood'
       END,
       TIMESTAMPADD(DAY, MOD(family_id, 40) + IF(member_no = 1, 0, 21 + member_no), '2026-05-04'),
       TIMESTAMPADD(DAY, MOD(family_id, 40) + IF(member_no = 1, 0, 21 + member_no) + 1, '2026-05-04')
FROM demo_patients;


-- Each family starts with one NGS panel, including one-person families.
INSERT INTO analyses
    (analysis_id, sample_id, family_id, analysis_type, requested_panel_code,
     analysis_priority, analysis_status, analysis_outcome, instrument_id, run_date)
SELECT d.patient_id, s.sample_id, d.family_id, 'NGS', d.panel_code,
       IF(MOD(d.patient_id, 7) = 0 OR MOD(d.patient_id, 19) = 0, 'urgent', 'standard'),
       'completed',
       IF(d.detected_variant_id IS NULL, 'no_reportable_variant', 'variant_detected'),
       1 + MOD(d.family_id, 2), TIMESTAMPADD(DAY, 5, s.sampling_date)
FROM demo_patients AS d JOIN samples AS s ON s.sample_id = d.patient_id
WHERE d.member_no = 1;

-- Relatives test only the family's variant and link to the original NGS order.
INSERT INTO analyses
    (analysis_id, sample_id, family_id, analysis_type, target_variant_id, index_analysis_id,
     analysis_priority, analysis_status, analysis_outcome, instrument_id, run_date)
SELECT d.patient_id, s.sample_id, d.family_id, 'Sanger', d.target_variant_id, idx.analysis_id,
       IF(MOD(d.patient_id, 7) = 0 OR MOD(d.patient_id, 19) = 0, 'urgent', 'standard'),
       'completed',
       IF(d.detected_variant_id IS NULL, 'family_variant_not_detected', 'variant_detected'),
       3, TIMESTAMPADD(DAY, 3, s.sampling_date)
FROM demo_patients AS d JOIN samples AS s ON s.sample_id = d.patient_id
JOIN analyses AS idx ON idx.ngs_family_id = d.family_id
WHERE d.member_no > 1;

INSERT INTO results (analysis_id, variant_id)
SELECT patient_id, detected_variant_id
FROM demo_patients WHERE detected_variant_id IS NOT NULL;

-- Every completed analysis gets one report. Vary its review stage and set
-- dates and approving geneticists only after the report has been signed.
INSERT INTO reports
    (analysis_id, report_status, interpreting_geneticist_id, approving_geneticist_id,
     report_date, report_comment)
SELECT a.analysis_id,
       CASE WHEN MOD(a.analysis_id, 13) = 0 THEN 'draft'
            WHEN MOD(a.analysis_id, 7) = 0 THEN 'in review' ELSE 'signed' END,
       IF(MOD(a.analysis_id, 13) = 0, NULL, 1 + MOD(a.analysis_id, 2)),
       IF(MOD(a.analysis_id, 13) = 0 OR MOD(a.analysis_id, 7) = 0, NULL, 2 - MOD(a.analysis_id, 2)),
       IF(MOD(a.analysis_id, 13) = 0 OR MOD(a.analysis_id, 7) = 0, NULL,
          TIMESTAMPADD(DAY, 1 + MOD(a.analysis_id, 8), a.run_date)),
       CASE
           WHEN v.clinvar_germline_classification = 'Uncertain significance'
               THEN CONCAT('Fictional panel: variant of uncertain significance, ', v.variant_hgvs, '.')
           WHEN a.analysis_outcome = 'variant_detected' AND a.analysis_type = 'Sanger'
               THEN CONCAT('Fictional Sanger test: target detected, ', v.variant_hgvs, '.')
           WHEN a.analysis_outcome = 'variant_detected'
               THEN CONCAT('Fictional NGS panel: variant detected, ', v.variant_hgvs, '.')
           WHEN a.analysis_outcome = 'family_variant_not_detected'
               THEN CONCAT('Fictional family test: target not detected, ', target.variant_hgvs, '.')
           ELSE 'Fictional panel: no reportable variant found.'
       END
FROM analyses AS a
LEFT JOIN results AS r ON r.analysis_id = a.analysis_id
LEFT JOIN variants AS v ON v.variant_id = r.variant_id
LEFT JOIN variants AS target ON target.variant_id = a.target_variant_id;

COMMIT;
DROP TEMPORARY TABLE demo_patients;
DROP TEMPORARY TABLE demo_roster;
DROP TEMPORARY TABLE demo_family_seed;

-- Each family has one NGS analysis. Both mismatch counters should be zero.
SELECT analysis_type, COUNT(*) AS analyses FROM analyses GROUP BY analysis_type;
SELECT (SELECT COUNT(*) FROM patients) AS patients,
       (SELECT COUNT(*) FROM families) AS families,
       (SELECT COUNT(*) FROM variants) AS variants,
       (SELECT COUNT(ensembl_variant_id) FROM variants) AS ensembl_links,
       (SELECT COUNT(*) FROM reports) AS reports,
       (SELECT COUNT(*) FROM samples AS s
        WHERE NOT EXISTS (
            SELECT 1 FROM analyses AS a WHERE a.sample_id = s.sample_id AND a.analysis_status = 'completed'
        )) AS samples_without_completed_analysis,
       (SELECT COUNT(*)
        FROM v_variant_findings AS v JOIN families AS f ON f.family_id = v.family_id
        WHERE f.familial_variant_id IS NOT NULL AND v.variant_id <> f.familial_variant_id)
       AS family_variant_mismatches;

SELECT requested_panel_code, COUNT(DISTINCT variant_id) AS distinct_variants
FROM v_variant_findings GROUP BY requested_panel_code ORDER BY requested_panel_code;

SELECT i.instrument_name, a.analysis_priority, COUNT(*) AS analyses
FROM analyses AS a JOIN instruments AS i ON i.instrument_id = a.instrument_id
GROUP BY i.instrument_name, a.analysis_priority ORDER BY i.instrument_name, a.analysis_priority;

SELECT * FROM v_panel_gene_statistics WHERE panel_code = 'HNPCC' ORDER BY gene_symbol;

SELECT variant_rank, variant_hgvs, patient_count
FROM v_variant_rankings WHERE gene_symbol = 'MLH1' ORDER BY variant_rank;

SELECT sample_id, freezer_number, rack_number, box_number, position_number
FROM v_sample_storage WHERE sample_id = 1;

-- To register a new family before inserting a patient:
-- INSERT INTO families (familial_variant_id) VALUES (NULL);
-- SELECT LAST_INSERT_ID() AS new_family_id;
-- Use that ID for the new patient, or assign the existing family_id of a known relative.
