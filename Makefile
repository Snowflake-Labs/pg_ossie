EXTENSION = pg_ossie
DATA = sql/pg_ossie--0.1.0.sql
REGRESS = pg_ossie_setup pg_ossie_regress

# Bootstrap script loads extension SQL without requiring CREATE EXTENSION.
sql/pg_ossie_setup.sql: sql/pg_ossie--0.1.0.sql
	@echo 'CREATE SCHEMA IF NOT EXISTS ossie;' > $@
	@tail -n +2 $< >> $@

EXTRA_CLEAN = sql/pg_ossie_setup.sql

PG_CONFIG ?= pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
include $(PGXS)

installcheck: sql/pg_ossie_setup.sql
