# pg_ossie

A PostgreSQL extension for storing and retrieving [Apache Ossie (incubating)](https://github.com/apache/ossie) documents. One YAML document per schema, queryable via simple SQL functions.

External agents or tools generate the Ossie files; this extension stores them in-database so any agent can ask a Postgres database to describe itself semantically.

## Requirements

- PostgreSQL 13 or later

## Installation

```bash
# From the extension directory
make install

# Or specify a custom pg_config
make PG_CONFIG=/path/to/pg_config install
```

Then in your database:

```sql
CREATE EXTENSION pg_ossie;
```

## Usage

### Store an Ossie document

```sql
SELECT ossie.set('public', $OSSIE$
semantic_model:
  - name: public
    description: E-commerce application schema
    datasets:
      - name: orders
        source: mydb.public.orders
        primary_key: [id]
        fields:
          - name: id
            expression:
              dialects:
                - dialect: ANSI_SQL
                  expression: id
          - name: total
            expression:
            
              dialects:
                - dialect: ANSI_SQL
                  expression: total
            description: Order total in USD
$OSSIE$);
-- After validating externally: ossie.set(..., p_validated => true)
```

`ossie.set()` emits a `WARNING` reminding you to validate first. Silence it for the session with `SET ossie.warn_on_set = off`, or pass `p_validated => true` after running the external validator.

### Validation guidance

```sql
SELECT ossie.validation_info();
```

Returns instructions for validating with the [official Ossie validator](https://github.com/apache/ossie/tree/main/validation) before storing. The extension does not parse or validate YAML itself.

### Retrieve an Ossie document

```sql
SELECT ossie.get('public');
```

### List all stored documents

```sql
SELECT * FROM ossie.list();
```

Returns `schema_name`, `spec_version`, `updated_at`, and `updated_by` for every stored document.

### Delete a document

```sql
SELECT ossie.delete('public');
-- Returns true if a document was removed, false otherwise
```

### Export schema metadata as a starter document

```sql
SELECT ossie.export_comments('public');
```

This introspects `pg_catalog` for the given schema and produces a starter Ossie YAML document containing:

- All tables and views with their `COMMENT ON` descriptions
- All columns with types, expressions, and comments
- Primary keys and unique constraints
- Foreign key relationships
- Time dimension detection for date/timestamp columns
- Non-numeric columns (text, boolean, enum, ...) as dimensions; numeric columns as facts
- A top-level `version` so importers that require it (e.g. Snowflake) accept the document

All identifiers and descriptions are emitted as quoted, escaped YAML strings.

To target another engine, rewrite dataset sources and fold identifiers to uppercase:

```sql
-- source: PG_OSSIE_TALK.BLUEBOX.RENTAL, names like RENTAL_ID
SELECT ossie.export_comments('bluebox', 'PG_OSSIE_TALK.BLUEBOX', p_upper_names => true);
```

The output is intended as a starting point for an external agent to enrich into a full Ossie document, then store back via `ossie.set()`. Exported YAML includes a header comment pointing at the validation workflow.

## Typical workflow

```
1. Install pg_ossie in your database
2. Run ossie.export_comments('public') to get a schema snapshot
3. Work with an external AI agent to create an enriched file with
   business context, metrics, AI context, and synonyms
4. Validate the enriched YAML with the Ossie validator
     (see SELECT ossie.validation_info() for commands)
5. The agent calls ossie.set('public', '<enriched yaml>', p_validated => true)
6. Any consuming agent calls ossie.get('public') to understand the schema
7. Repeat steps 2-6 as the schema evolves
```

## Storage

The extension creates an `ossie` schema containing a single `documents` table:

| Column | Type | Description |
|--------|------|-------------|
| `schema_name` | text (PK) | The Postgres schema this document describes |
| `document` | text | The full Ossie YAML content |
| `spec_version` | text | Ossie spec version (default: `0.1.1`) |
| `created_at` | timestamptz | When the document was first stored |
| `updated_at` | timestamptz | When the document was last updated |
| `updated_by` | text | Who or what last updated the document |

## Ossie Specification

This extension stores documents conforming to the [Ossie Core Metadata Specification](https://github.com/apache/ossie/blob/main/core-spec/spec.md). Validation is performed externally via the [Ossie validator](https://github.com/apache/ossie/tree/main/validation); `ossie.validation_info()` and the `ossie.set()` warning remind callers to run it before storing.

## Testing

Regression tests use the standard PostgreSQL `pg_regress` harness via PGXS. You need a running PostgreSQL server.

```bash
make installcheck
```

This runs two scripts:

- `sql/pg_ossie_setup.sql` — loads extension objects (generated from `sql/pg_ossie--0.1.0.sql`)
- `sql/pg_ossie_regress.sql` — exercises `ossie.get`, `ossie.set`, `ossie.delete`, `ossie.list`, `ossie.export_comments`, and `ossie.validation_info`

Expected output lives in `expected/`. After changing behavior, re-run `make installcheck`, inspect `results/` if a test fails, and update the matching `expected/*.out` file when the new output is correct.

## License

Apache 2.0
