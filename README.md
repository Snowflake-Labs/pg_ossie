# pg_osi

A PostgreSQL extension for storing and retrieving [Open Semantic Interchange (OSI)](https://open-semantic-interchange.org/) documents. One YAML document per schema, queryable via simple SQL functions.

External agents or tools generate the OSI files; this extension stores them in-database so any agent can ask a Postgres database to describe itself semantically.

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
CREATE EXTENSION pg_osi;
```

## Usage

### Store an OSI document

```sql
SELECT osi.set('public', $OSI$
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
$OSI$);
-- After validating externally: osi.set(..., p_validated => true)
```

`osi.set()` emits a `WARNING` reminding you to validate first. Silence it for the session with `SET osi.warn_on_set = off`, or pass `p_validated => true` after running the external validator.

### Validation guidance

```sql
SELECT osi.validation_info();
```

Returns instructions for validating with the [official OSI validator](https://github.com/open-semantic-interchange/OSI/tree/main/validation) before storing. The extension does not parse or validate YAML itself.

### Retrieve an OSI document

```sql
SELECT osi.get('public');
```

### List all stored documents

```sql
SELECT * FROM osi.list();
```

Returns `schema_name`, `spec_version`, `updated_at`, and `updated_by` for every stored document.

### Delete a document

```sql
SELECT osi.delete('public');
-- Returns true if a document was removed, false otherwise
```

### Export schema metadata as a starter document

```sql
SELECT osi.export_comments('public');
```

This introspects `pg_catalog` for the given schema and produces a starter OSI YAML document containing:

- All tables and views with their `COMMENT ON` descriptions
- All columns with types, expressions, and comments
- Primary keys and unique constraints
- Foreign key relationships
- Time dimension detection for date/timestamp columns

The output is intended as a starting point for an external agent to enrich into a full OSI document, then store back via `osi.set()`. Exported YAML includes a header comment pointing at the validation workflow.

## Typical workflow

```
1. Install pg_osi in your database
2. Run osi.export_comments('public') to get a schema snapshot
3. Work with an external AI agent to create an enriched file with
   business context, metrics, AI context, and synonyms
4. Validate the enriched YAML with the OSI validator
     (see SELECT osi.validation_info() for commands)
5. The agent calls osi.set('public', '<enriched yaml>', p_validated => true)
6. Any consuming agent calls osi.get('public') to understand the schema
7. Repeat steps 2-6 as the schema evolves
```

## Storage

The extension creates an `osi` schema containing a single `documents` table:

| Column | Type | Description |
|--------|------|-------------|
| `schema_name` | text (PK) | The Postgres schema this document describes |
| `document` | text | The full OSI YAML content |
| `spec_version` | text | OSI spec version (default: `0.1.1`) |
| `created_at` | timestamptz | When the document was first stored |
| `updated_at` | timestamptz | When the document was last updated |
| `updated_by` | text | Who or what last updated the document |

## OSI Specification

This extension stores documents conforming to the [OSI Core Metadata Specification](https://github.com/open-semantic-interchange/OSI/blob/main/core-spec/spec.md). Validation is performed externally via the [OSI validator](https://github.com/open-semantic-interchange/OSI/tree/main/validation); `osi.validation_info()` and the `osi.set()` warning remind callers to run it before storing.

## Testing

Regression tests use the standard PostgreSQL `pg_regress` harness via PGXS. You need a running PostgreSQL server.

```bash
make installcheck
```

This runs two scripts:

- `sql/pg_osi_setup.sql` — loads extension objects (generated from `sql/pg_osi--0.1.0.sql`)
- `sql/pg_osi_regress.sql` — exercises `osi.get`, `osi.set`, `osi.delete`, `osi.list`, `osi.export_comments`, and `osi.validation_info`

Expected output lives in `expected/`. After changing behavior, re-run `make installcheck`, inspect `results/` if a test fails, and update the matching `expected/*.out` file when the new output is correct.

## License

Apache 2.0
