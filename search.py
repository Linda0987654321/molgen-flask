"""Validate search input and interpret coding positions stored in HGVS text."""

import re

import database

GENE_SYMBOL = re.compile(r"[A-Z0-9][A-Z0-9-]{0,31}")
POSITION = r"([1-9][0-9]{0,8})([+-][1-9][0-9]{0,8})?"
POSITION_INPUT = re.compile(rf"(?:c\.)?{POSITION}", re.IGNORECASE)
CODING_RANGE = re.compile(rf"c\.{POSITION}(?:_{POSITION})?")
FULL_HGVS = re.compile(r"NM_[0-9]+\.[0-9]+:c\.[A-Za-z0-9_+*>?=()\-]+", re.IGNORECASE)
OUTCOMES = {
    "variant_detected": "Variant detected",
    "family_variant_not_detected": "Family variant not detected",
    "no_reportable_variant": "No reportable variant",
    "no_gene_finding": "No recorded finding for this gene",
    "inconclusive": "Inconclusive",
    "pending": "Pending",
}
SORT_LABELS = {
    "coding": "Gene and coding position",
    "patient": "Patient name",
    "family": "Family ID",
    "sample": "Sample ID",
}


def clean_criteria(arguments):
    # One request can search by gene (with optional position), HGVS, or family.
    return {
        key: arguments.get(key, "").strip()
        for key in ("gene", "position", "hgvs", "family_id", "filter_family", "sort", "order")
    }


def parse_positive_id(value, label):
    if not re.fullmatch(r"[0-9]{1,10}", value) or not 1 <= int(value) <= 4294967295:
        raise ValueError(f"{label} must be a positive whole number.")
    return int(value)


def coding_span(hgvs):
    # An offset distinguishes c.942 from c.942+3. A range includes both ends.
    match = CODING_RANGE.match(hgvs.partition(":")[2])
    if match is None:
        return None
    start, start_offset, end, end_offset = match.groups()
    first = (int(start), int(start_offset or 0))
    last = (int(end), int(end_offset or 0)) if end else first
    return first, last


def prepare_rows(rows, sort="coding", order="asc"):
    # Presentation fields stay here so both the HTML and API use the same labels.
    for row in rows:
        row["outcome"] = row.get("analysis_outcome", "variant_detected")
        row["outcome_label"] = OUTCOMES.get(row["outcome"], "Awaiting a test result")
        row["display_gene"] = row["gene_symbol"] or row.get("target_gene_symbol")
        row["display_hgvs"] = row["variant_hgvs"] or row.get("target_hgvs")
        row["display_variant_id"] = row["variant_id"] or row.get("target_variant_id")

    def coding_key(row):
        hgvs = row["display_hgvs"] or ""
        span = coding_span(hgvs)
        return (
            row["display_gene"] or "~", span is None, span or ((0, 0), (0, 0)), hgvs,
        )

    keys = {
        "coding": coding_key,
        "patient": lambda row: (row["last_name"].casefold(), row["first_name"].casefold()),
        "family": lambda row: (row["family_id"],),
        "sample": lambda row: (row["sample_id"] is None, row["sample_id"] or 0),
    }
    return sorted(
        rows,
        key=lambda row: (*keys[sort](row), row["patient_id"], row["analysis_id"] or 0),
        reverse=order == "desc",
    )


def run_search(criteria):
    gene, position = criteria["gene"].upper(), criteria["position"]
    hgvs, family = criteria["hgvs"], criteria["family_id"]
    if sum(bool(value) for value in (gene, hgvs, family)) != 1 or (position and not gene):
        raise ValueError("Use one search at a time. A coding position needs a gene symbol.")

    filter_family = (
        parse_positive_id(criteria["filter_family"], "Family filter") if criteria["filter_family"] else None
    )
    sort, order = criteria["sort"] or "coding", criteria["order"] or "asc"
    if sort not in SORT_LABELS or order not in {"asc", "desc"}:
        raise ValueError("Choose a valid sort order.")

    if gene:
        if GENE_SYMBOL.fullmatch(gene) is None:
            raise ValueError("Enter a gene symbol such as BRCA1 or MLH1.")
        match = POSITION_INPUT.fullmatch(position) if position else None
        if position and match is None:
            raise ValueError("Enter a coding position such as c.69 or c.942+3.")
        rows = database.gene_findings(gene) + database.targeted_negative_findings(symbol=gene)
        if match is not None:
            coordinate = (int(match[1]), int(match[2] or 0))
            rows = [
                row for row in rows
                if (span := coding_span(row["variant_hgvs"] or row["target_hgvs"]))
                and span[0] <= coordinate <= span[1]
            ]
        else:
            rows.extend(database.gene_panel_tests_without_finding(gene))
        search_label = f"{gene} · {position}" if position else gene
    elif hgvs:
        if len(hgvs) > 255 or FULL_HGVS.fullmatch(hgvs) is None:
            raise ValueError("Enter a full HGVS name such as NM_007294.4:c.68_69del.")
        rows = database.hgvs_findings(hgvs) + database.targeted_negative_findings(hgvs=hgvs)
        search_label = hgvs
    else:
        family_id = parse_positive_id(family, "Family ID")
        rows = database.family_findings(family_id)
        search_label = f"Family {family_id}"

    if filter_family is not None:
        rows = [row for row in rows if row["family_id"] == filter_family]
    return prepare_rows(rows, sort, order), search_label
