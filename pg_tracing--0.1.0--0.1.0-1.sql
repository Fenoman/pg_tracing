/* contrib/pg_tracing/pg_tracing--0.1.0--0.1.0-1.sql */

-- complain if script is sourced in psql, rather than via ALTER EXTENSION
\echo Use "ALTER EXTENSION pg_tracing UPDATE TO '0.1.0-1'" to load this file. \quit

-- Spans include query texts and parameter values of all sessions. Reading
-- them is limited to superusers and members of pg_read_all_stats.
REVOKE ALL ON FUNCTION pg_tracing_json_spans() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pg_tracing_json_spans() TO pg_read_all_stats;

-- pg_tracing_peek_spans and pg_tracing_consume_spans are granted to
-- pg_read_all_stats. A view calls functions with the privileges of the
-- querying role, so the role needs EXECUTE on pg_tracing_spans as well.
GRANT EXECUTE ON FUNCTION pg_tracing_spans(boolean) TO pg_read_all_stats;
