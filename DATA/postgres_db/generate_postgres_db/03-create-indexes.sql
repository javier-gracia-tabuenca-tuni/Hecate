-- ================================================
-- Indexes for the lookups the Hecate API runs (api/sql/*.sql).
-- Primary keys are created in 02-create-tables.sql; these cover the
-- other columns the API filters on. Created after loading (faster).
-- ================================================

\set ON_ERROR_STOP on
SET search_path TO :VOCAB_SCHEMA;

CREATE INDEX IF NOT EXISTS idx_concept_code ON concept (concept_code);
CREATE INDEX IF NOT EXISTS idx_concept_relationship_id_2 ON concept_relationship (concept_id_2);
CREATE INDEX IF NOT EXISTS idx_concept_synonym_concept_id ON concept_synonym (concept_id);
CREATE INDEX IF NOT EXISTS idx_concept_ancestor_descendant ON concept_ancestor (descendant_concept_id);
CREATE INDEX IF NOT EXISTS idx_phoebe_concept_id_1 ON phoebe (concept_id_1);

ANALYZE;
