-- Regression tests for pg_ossie

-- validation_info returns external validator guidance
SELECT length(ossie.validation_info()) > 100 AS has_validation_info;

-- get returns NULL when no document is stored
SELECT ossie.get('missing_schema') IS NULL AS get_missing;

-- silence validation warnings for bulk tests below
SET ossie.warn_on_set = off;

-- set and get round-trip
SELECT ossie.set('demo', $doc$
semantic_model:
  - name: demo
    description: Test schema
$doc$);

SELECT ossie.get('demo') AS get_stored;

-- upsert replaces document and updated_by
SELECT ossie.set('demo', $doc$
semantic_model:
  - name: demo
    description: Updated
$doc$, 'regression_tester');

SELECT ossie.get('demo') AS get_after_upsert;

SELECT schema_name, spec_version, updated_by
FROM ossie.list()
WHERE schema_name = 'demo';

-- delete returns true when a row existed, false otherwise
SELECT ossie.delete('demo') AS delete_existing;
SELECT ossie.delete('demo') AS delete_missing;
SELECT ossie.get('demo') IS NULL AS get_after_delete;

-- export_comments: structural checks on introspected metadata
CREATE SCHEMA ossie_regress_test;

CREATE TABLE ossie_regress_test.orders (
    id int PRIMARY KEY,
    total numeric,
    created_at timestamptz
);

COMMENT ON SCHEMA ossie_regress_test IS 'Regression test schema';
COMMENT ON TABLE ossie_regress_test.orders IS 'Order table';
COMMENT ON COLUMN ossie_regress_test.orders.total IS 'Order total in USD';

SELECT ossie.export_comments('ossie_regress_test') LIKE '%validate.py%' AS has_validation_comment;
SELECT ossie.export_comments('ossie_regress_test') LIKE '%semantic_model:%' AS has_semantic_model;
SELECT ossie.export_comments('ossie_regress_test') LIKE '%Order table%' AS has_table_comment;
SELECT ossie.export_comments('ossie_regress_test') LIKE '%Order total in USD%' AS has_column_comment;
SELECT ossie.export_comments('ossie_regress_test') LIKE '%primary_key: ["id"]%' AS has_primary_key;
SELECT ossie.export_comments('ossie_regress_test') LIKE '%is_time: true%' AS has_time_dimension;
SELECT ossie.export_comments('ossie_regress_test') LIKE E'%\nversion: "0.1.1"\n%' AS has_version;

-- full export: text dimensions, composite FK pairing, escaping, quoting
CREATE TABLE ossie_regress_test.region (
    country text,
    code    text,
    yes     boolean,
    PRIMARY KEY (country, code)
);

CREATE TABLE ossie_regress_test.store (
    id      int PRIMARY KEY,
    state   text,
    country text,
    code    text,
    FOREIGN KEY (country, code) REFERENCES ossie_regress_test.region (country, code)
);

COMMENT ON COLUMN ossie_regress_test.store.state IS E'Two-letter "state" code\nwith a C:\\path';

SELECT ossie.export_comments('ossie_regress_test') AS full_export;

-- source prefix and uppercase names for Snowflake
SELECT ossie.export_comments('ossie_regress_test', 'PG_OSSIE_TALK.BLUEBOX', true) AS snowflake_export;

-- yaml_quote round-trips special characters
SELECT ossie.yaml_quote(E'a"b\\c\nd') AS quoted;

DROP SCHEMA ossie_regress_test CASCADE;

-- ossie.set warns by default; p_validated and ossie.warn_on_set suppress it
SET ossie.warn_on_set = on;
SELECT ossie.set('warn_demo', 'semantic_model: []');
SELECT ossie.set('warn_demo', 'semantic_model: []', p_validated => true);
SET ossie.warn_on_set = off;
SELECT ossie.delete('warn_demo');
