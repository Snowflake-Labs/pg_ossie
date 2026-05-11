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
```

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

The output is intended as a starting point for an external agent to enrich into a full OSI document, then store back via `osi.set()`.

## Typical workflow

```
1. Install pg_osi in your database
2. Run osi.export_comments('public') to get a schema snapshot
3. Feed that to an external agent that enriches it with
   business context, metrics, AI context, and synonyms
4. The agent calls osi.set('public', '<enriched yaml>')
5. Any consuming agent calls osi.get('public') to understand the schema
6. Repeat steps 2-5 as the schema evolves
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

This extension stores documents conforming to the [OSI Core Metadata Specification](https://github.com/open-semantic-interchange/OSI/blob/main/core-spec/spec.md). The extension does not validate YAML content -- validation is the responsibility of the document generator.

## License

Apache 2.0
