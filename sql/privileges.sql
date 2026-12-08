--
-- Access to spans
--
-- Spans include query texts and parameter values of all sessions. Only
-- superusers and members of pg_read_all_stats may read them, with
-- pg_tracing_json_spans or with the views over pg_tracing_spans.
-- The cleanup test drops the extension, so this test creates its own.
--
CREATE ROLE regress_pg_tracing_reader;
CREATE ROLE regress_pg_tracing_stats IN ROLE pg_read_all_stats;

-- Version 0.1.0 grants pg_tracing_json_spans to PUBLIC and pg_tracing_spans
-- to superusers only
CREATE EXTENSION pg_tracing VERSION '0.1.0';
SET ROLE regress_pg_tracing_reader;
SELECT pg_tracing_json_spans() IS NOT NULL AS json_spans;
RESET ROLE;
SET ROLE regress_pg_tracing_stats;
SELECT count(*) >= 0 AS peek_spans FROM pg_tracing_peek_spans;
RESET ROLE;

-- Update to the default version
ALTER EXTENSION pg_tracing UPDATE;
SELECT extversion FROM pg_extension WHERE extname = 'pg_tracing';
SET ROLE regress_pg_tracing_reader;
SELECT pg_tracing_json_spans() IS NOT NULL AS json_spans;
SELECT count(*) >= 0 AS peek_spans FROM pg_tracing_peek_spans;
RESET ROLE;
SET ROLE regress_pg_tracing_stats;
SELECT pg_tracing_json_spans() IS NOT NULL AS json_spans;
SELECT count(*) >= 0 AS peek_spans FROM pg_tracing_peek_spans;
RESET ROLE;

-- A fresh install of the default version has the same privileges
DROP EXTENSION pg_tracing;
CREATE EXTENSION pg_tracing;
SELECT extversion FROM pg_extension WHERE extname = 'pg_tracing';
SET ROLE regress_pg_tracing_reader;
SELECT pg_tracing_json_spans() IS NOT NULL AS json_spans;
SELECT count(*) >= 0 AS peek_spans FROM pg_tracing_peek_spans;
RESET ROLE;
SET ROLE regress_pg_tracing_stats;
SELECT pg_tracing_json_spans() IS NOT NULL AS json_spans;
SELECT count(*) >= 0 AS peek_spans FROM pg_tracing_peek_spans;
RESET ROLE;

DROP EXTENSION pg_tracing;
DROP ROLE regress_pg_tracing_reader;
DROP ROLE regress_pg_tracing_stats;
