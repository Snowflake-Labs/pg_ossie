EXTENSION = pg_osi
DATA = sql/pg_osi--0.1.0.sql
REGRESS = pg_osi_setup pg_osi_regress

# Bootstrap script loads extension SQL without requiring CREATE EXTENSION.
sql/pg_osi_setup.sql: sql/pg_osi--0.1.0.sql
	@echo 'CREATE SCHEMA IF NOT EXISTS osi;' > $@
	@tail -n +2 $< >> $@

EXTRA_CLEAN = sql/pg_osi_setup.sql

PG_CONFIG ?= pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
include $(PGXS)

installcheck: sql/pg_osi_setup.sql
