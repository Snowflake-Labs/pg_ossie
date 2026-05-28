-- Regression tests for pg_osi

-- validation_info returns external validator guidance
SELECT length(osi.validation_info()) > 100 AS has_validation_info;

-- get returns NULL when no document is stored
SELECT osi.get('missing_schema') IS NULL AS get_missing;

-- silence validation warnings for bulk tests below
SET osi.warn_on_set = off;

-- set and get round-trip
SELECT osi.set('demo', $doc$
semantic_model:
  - name: demo
    description: Test schema
$doc$);

SELECT osi.get('demo') AS get_stored;

-- upsert replaces document and updated_by
SELECT osi.set('demo', $doc$
semantic_model:
  - name: demo
    description: Updated
$doc$, 'regression_tester');

SELECT osi.get('demo') AS get_after_upsert;

SELECT schema_name, spec_version, updated_by
FROM osi.list()
WHERE schema_name = 'demo';

-- delete returns true when a row existed, false otherwise
SELECT osi.delete('demo') AS delete_existing;
SELECT osi.delete('demo') AS delete_missing;
SELECT osi.get('demo') IS NULL AS get_after_delete;

-- export_comments: structural checks on introspected metadata
CREATE SCHEMA osi_regress_test;

CREATE TABLE osi_regress_test.orders (
    id int PRIMARY KEY,
    total numeric,
    created_at timestamptz
);

COMMENT ON SCHEMA osi_regress_test IS 'Regression test schema';
COMMENT ON TABLE osi_regress_test.orders IS 'Order table';
COMMENT ON COLUMN osi_regress_test.orders.total IS 'Order total in USD';

SELECT osi.export_comments('osi_regress_test') LIKE '%validate.py%' AS has_validation_comment;
SELECT osi.export_comments('osi_regress_test') LIKE '%semantic_model:%' AS has_semantic_model;
SELECT osi.export_comments('osi_regress_test') LIKE '%Order table%' AS has_table_comment;
SELECT osi.export_comments('osi_regress_test') LIKE '%Order total in USD%' AS has_column_comment;
SELECT osi.export_comments('osi_regress_test') LIKE '%primary_key: [id]%' AS has_primary_key;
SELECT osi.export_comments('osi_regress_test') LIKE '%is_time: true%' AS has_time_dimension;

DROP SCHEMA osi_regress_test CASCADE;

-- osi.set warns by default; p_validated and osi.warn_on_set suppress it
SET osi.warn_on_set = on;
SELECT osi.set('warn_demo', 'semantic_model: []');
SELECT osi.set('warn_demo', 'semantic_model: []', p_validated => true);
SET osi.warn_on_set = off;
SELECT osi.delete('warn_demo');
