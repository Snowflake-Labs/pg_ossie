\echo Use "CREATE EXTENSION pg_ossie" to load this file. \quit

-- ---------------------------------------------------------------------------
-- pg_ossie -- Apache Ossie document storage for PostgreSQL
-- ---------------------------------------------------------------------------

CREATE TABLE ossie.documents (
    schema_name  text        PRIMARY KEY,
    document     text        NOT NULL,
    spec_version text        NOT NULL DEFAULT '0.1.1',
    created_at   timestamptz NOT NULL DEFAULT now(),
    updated_at   timestamptz NOT NULL DEFAULT now(),
    updated_by   text        NOT NULL DEFAULT current_user
);

COMMENT ON TABLE ossie.documents IS
    'Stores one Ossie (Apache Ossie) YAML document per database schema.';

-- ---------------------------------------------------------------------------
-- ossie_get: retrieve the Ossie document for a schema
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ossie.get(p_schema text)
RETURNS text
LANGUAGE sql STABLE
AS $$
    SELECT document FROM ossie.documents WHERE schema_name = p_schema;
$$;

COMMENT ON FUNCTION ossie.get(text) IS
    'Return the stored Ossie YAML document for the given schema, or NULL if none exists.';

-- ---------------------------------------------------------------------------
-- ossie_validation_info: point callers at the external Ossie validator
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ossie.validation_info()
RETURNS text
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
AS $$
    SELECT $info$
pg_ossie stores Ossie YAML but does not validate it. Before calling ossie.set(), validate your document with the official Ossie validator:

  git clone https://github.com/apache/ossie.git
  pip install pyyaml jsonschema sqlglot
  python ossie/validation/validate.py your_model.yaml

Validator: https://github.com/apache/ossie/tree/main/validation
Schema:    https://github.com/apache/ossie/blob/main/core-spec/ossie-schema.json

To silence the ossie.set() reminder in this session: SET ossie.warn_on_set = off;
To skip the reminder for one write after validating: ossie.set(..., p_validated => true)
$info$;
$$;

COMMENT ON FUNCTION ossie.validation_info() IS
    'Return instructions for validating Ossie YAML with the external Ossie validator before storing.';

-- ---------------------------------------------------------------------------
-- ossie_set: upsert an Ossie document for a schema
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ossie.set(
    p_schema     text,
    p_document   text,
    p_updated_by text DEFAULT current_user,
    p_validated  boolean DEFAULT false
)
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
    IF NOT p_validated
       AND coalesce(current_setting('ossie.warn_on_set', true), 'on') <> 'off'
    THEN
        RAISE WARNING 'ossie.set() does not validate YAML. Validate with the Ossie validator before storing; see ossie.validation_info().';
    END IF;

    INSERT INTO ossie.documents (schema_name, document, updated_by)
    VALUES (p_schema, p_document, p_updated_by)
    ON CONFLICT (schema_name) DO UPDATE
        SET document   = EXCLUDED.document,
            updated_at = now(),
            updated_by = EXCLUDED.updated_by;
END;
$$;

COMMENT ON FUNCTION ossie.set(text, text, text, boolean) IS
    'Store or replace the Ossie YAML document for a schema. Uses upsert semantics. Does not validate YAML; see ossie.validation_info(). Pass p_validated => true after external validation, or SET ossie.warn_on_set = off to silence the reminder.';

-- ---------------------------------------------------------------------------
-- ossie_delete: remove an Ossie document
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ossie.delete(p_schema text)
RETURNS boolean
LANGUAGE plpgsql
AS $$
DECLARE
    rows_deleted integer;
BEGIN
    DELETE FROM ossie.documents WHERE schema_name = p_schema;
    GET DIAGNOSTICS rows_deleted = ROW_COUNT;
    RETURN rows_deleted > 0;
END;
$$;

COMMENT ON FUNCTION ossie.delete(text) IS
    'Remove the stored Ossie document for a schema. Returns true if a document was deleted.';

-- ---------------------------------------------------------------------------
-- ossie_list: list all schemas with stored Ossie documents
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ossie.list()
RETURNS TABLE (
    schema_name  text,
    spec_version text,
    updated_at   timestamptz,
    updated_by   text
)
LANGUAGE sql STABLE
AS $$
    SELECT d.schema_name, d.spec_version, d.updated_at, d.updated_by
    FROM ossie.documents d
    ORDER BY d.schema_name;
$$;

COMMENT ON FUNCTION ossie.list() IS
    'List all schemas that have a stored Ossie document.';

-- ---------------------------------------------------------------------------
-- YAML helpers for export_comments
-- ---------------------------------------------------------------------------
-- Double-quoted YAML scalar: escapes backslash, quote, and control characters
-- so comments and identifiers like "yes", "null", or "a: b" stay strings.
CREATE OR REPLACE FUNCTION ossie.yaml_quote(p_value text)
RETURNS text
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
AS $$
    SELECT '"' ||
        replace(replace(replace(replace(replace(p_value,
            '\', '\\'),
            '"', '\"'),
            E'\n', '\n'),
            E'\r', '\r'),
            E'\t', '\t')
        || '"';
$$;

COMMENT ON FUNCTION ossie.yaml_quote(text) IS
    'Return the value as a double-quoted, escaped YAML scalar.';

-- Identifier as a quoted YAML scalar, optionally folded to uppercase.
CREATE OR REPLACE FUNCTION ossie.yaml_name(p_name text, p_upper boolean DEFAULT false)
RETURNS text
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
AS $$
    SELECT ossie.yaml_quote(CASE WHEN p_upper THEN upper(p_name) ELSE p_name END);
$$;

COMMENT ON FUNCTION ossie.yaml_name(text, boolean) IS
    'Return an identifier as a quoted YAML scalar, uppercased when p_upper is true.';

-- Flow sequence of identifiers, preserving array order: ["a", "b"]
CREATE OR REPLACE FUNCTION ossie.yaml_name_list(p_names text[], p_upper boolean DEFAULT false)
RETURNS text
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
AS $$
    SELECT '[' || string_agg(ossie.yaml_name(n, p_upper), ', ' ORDER BY ord) || ']'
    FROM unnest(p_names) WITH ORDINALITY AS u(n, ord);
$$;

COMMENT ON FUNCTION ossie.yaml_name_list(text[], boolean) IS
    'Return identifiers as a YAML flow sequence of quoted scalars.';

-- ---------------------------------------------------------------------------
-- ossie_export_comments: introspect pg_catalog to produce a starter document
-- ---------------------------------------------------------------------------
-- p_source_prefix: replaces the default "<current_database>.<schema>" prefix
--   on each dataset source, e.g. 'PG_OSSIE_TALK.BLUEBOX' for Snowflake.
-- p_upper_names: fold all identifiers to uppercase, matching Snowflake's
--   unquoted-identifier convention.
CREATE OR REPLACE FUNCTION ossie.export_comments(
    p_schema        text    DEFAULT 'public',
    p_source_prefix text    DEFAULT NULL,
    p_upper_names   boolean DEFAULT false
)
RETURNS text
LANGUAGE plpgsql STABLE
AS $$
DECLARE
    result        text := '';
    model_desc    text;
    source_prefix text;
    rec_table     record;
    rec_col       record;
    rec_uq        record;
    rec_fk        record;
    first_rel     boolean;
    first_uq      boolean;
    col_arr       text[];
BEGIN
    -- Schema description from pg_catalog
    SELECT obj_description(n.oid, 'pg_namespace')
    INTO model_desc
    FROM pg_namespace n
    WHERE n.nspname = p_schema;

    source_prefix := coalesce(p_source_prefix, current_database() || '.' || p_schema);
    IF p_upper_names THEN
        source_prefix := upper(source_prefix);
    END IF;

    result := result || '# Recommended: validate with Ossie validation/validate.py before calling ossie.set().' || E'\n';
    result := result || '# Run SELECT ossie.validation_info() for setup instructions.' || E'\n';
    result := result || E'\n';
    result := result || 'version: ' || ossie.yaml_quote('0.1.1') || E'\n';
    result := result || E'\n';
    result := result || 'semantic_model:' || E'\n';
    result := result || '  - name: ' || ossie.yaml_name(p_schema, p_upper_names) || E'\n';

    IF model_desc IS NOT NULL THEN
        result := result || '    description: ' || ossie.yaml_quote(model_desc) || E'\n';
    END IF;

    result := result || '    datasets:' || E'\n';

    -- Iterate over tables and views in the schema
    FOR rec_table IN
        SELECT c.relname AS table_name,
               obj_description(c.oid, 'pg_class') AS table_comment,
               c.oid AS table_oid
        FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = p_schema
          AND c.relkind IN ('r', 'v', 'm', 'p')
        ORDER BY c.relname
    LOOP
        result := result || '      - name: ' || ossie.yaml_name(rec_table.table_name, p_upper_names) || E'\n';
        result := result || '        source: ' || ossie.yaml_quote(source_prefix || '.' ||
            CASE WHEN p_upper_names THEN upper(rec_table.table_name) ELSE rec_table.table_name END) || E'\n';

        -- Primary key
        col_arr := NULL;
        SELECT array_agg(a.attname ORDER BY array_position(con.conkey, a.attnum))
        INTO col_arr
        FROM pg_constraint con
        JOIN pg_attribute a ON a.attrelid = con.conrelid AND a.attnum = ANY(con.conkey)
        WHERE con.conrelid = rec_table.table_oid
          AND con.contype = 'p';

        IF col_arr IS NOT NULL THEN
            result := result || '        primary_key: ' || ossie.yaml_name_list(col_arr, p_upper_names) || E'\n';
        END IF;

        -- Unique keys
        first_uq := true;
        FOR rec_uq IN
            SELECT array_agg(a.attname ORDER BY array_position(con.conkey, a.attnum)) AS uq_cols
            FROM pg_constraint con
            JOIN pg_attribute a ON a.attrelid = con.conrelid AND a.attnum = ANY(con.conkey)
            WHERE con.conrelid = rec_table.table_oid
              AND con.contype = 'u'
            GROUP BY con.oid
            ORDER BY con.oid
        LOOP
            IF first_uq THEN
                result := result || '        unique_keys:' || E'\n';
                first_uq := false;
            END IF;
            result := result || '          - ' || ossie.yaml_name_list(rec_uq.uq_cols, p_upper_names) || E'\n';
        END LOOP;

        IF rec_table.table_comment IS NOT NULL THEN
            result := result || '        description: ' || ossie.yaml_quote(rec_table.table_comment) || E'\n';
        END IF;

        -- Fields (columns)
        result := result || '        fields:' || E'\n';

        FOR rec_col IN
            SELECT a.attname AS col_name,
                   t.typcategory AS col_category,
                   col_description(a.attrelid, a.attnum) AS col_comment
            FROM pg_attribute a
            JOIN pg_type t ON t.oid = a.atttypid
            WHERE a.attrelid = rec_table.table_oid
              AND a.attnum > 0
              AND NOT a.attisdropped
            ORDER BY a.attnum
        LOOP
            result := result || '          - name: ' || ossie.yaml_name(rec_col.col_name, p_upper_names) || E'\n';
            result := result || '            expression:' || E'\n';
            result := result || '              dialects:' || E'\n';
            result := result || '                - dialect: ANSI_SQL' || E'\n';
            result := result || '                  expression: ' || ossie.yaml_name(rec_col.col_name, p_upper_names) || E'\n';

            -- Date/time types are time dimensions, numeric types stay facts,
            -- everything else (text, boolean, enum, uuid, ...) is a dimension.
            IF rec_col.col_category = 'D' THEN
                result := result || '            dimension:' || E'\n';
                result := result || '              is_time: true' || E'\n';
            ELSIF rec_col.col_category <> 'N' THEN
                result := result || '            dimension:' || E'\n';
                result := result || '              is_time: false' || E'\n';
            END IF;

            IF rec_col.col_comment IS NOT NULL THEN
                result := result || '            description: ' || ossie.yaml_quote(rec_col.col_comment) || E'\n';
            END IF;
        END LOOP;

    END LOOP;

    -- Relationships (foreign keys). Column pairs are unnested together so
    -- composite keys keep their from/to pairing.
    first_rel := true;
    FOR rec_fk IN
        SELECT con.conname AS fk_name,
               src_cls.relname AS from_table,
               tgt_cls.relname AS to_table,
               array_agg(src_att.attname ORDER BY k.ord) AS from_cols,
               array_agg(tgt_att.attname ORDER BY k.ord) AS to_cols
        FROM pg_constraint con
        JOIN pg_class src_cls ON src_cls.oid = con.conrelid
        JOIN pg_class tgt_cls ON tgt_cls.oid = con.confrelid
        JOIN pg_namespace n ON n.oid = src_cls.relnamespace
        CROSS JOIN LATERAL unnest(con.conkey, con.confkey) WITH ORDINALITY AS k(src_attnum, tgt_attnum, ord)
        JOIN pg_attribute src_att ON src_att.attrelid = con.conrelid AND src_att.attnum = k.src_attnum
        JOIN pg_attribute tgt_att ON tgt_att.attrelid = con.confrelid AND tgt_att.attnum = k.tgt_attnum
        WHERE n.nspname = p_schema
          AND con.contype = 'f'
        GROUP BY con.oid, con.conname, src_cls.relname, tgt_cls.relname
        ORDER BY con.conname
    LOOP
        IF first_rel THEN
            result := result || '    relationships:' || E'\n';
            first_rel := false;
        END IF;

        result := result || '      - name: ' || ossie.yaml_name(rec_fk.fk_name, p_upper_names) || E'\n';
        result := result || '        from: ' || ossie.yaml_name(rec_fk.from_table, p_upper_names) || E'\n';
        result := result || '        to: ' || ossie.yaml_name(rec_fk.to_table, p_upper_names) || E'\n';
        result := result || '        from_columns: ' || ossie.yaml_name_list(rec_fk.from_cols, p_upper_names) || E'\n';
        result := result || '        to_columns: ' || ossie.yaml_name_list(rec_fk.to_cols, p_upper_names) || E'\n';
    END LOOP;

    RETURN result;
END;
$$;

COMMENT ON FUNCTION ossie.export_comments(text, text, boolean) IS
    'Introspect pg_catalog for the given schema and produce a starter Ossie YAML document based on tables, columns, keys, foreign keys, and COMMENT ON descriptions. Optional p_source_prefix rewrites dataset sources for another engine; p_upper_names folds identifiers to uppercase.';
