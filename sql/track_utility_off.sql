-- With track_utility off, utility statements generate no spans. A root
-- utility statement is not traced and neither are its nested statements.
-- A utility statement nested in a traced statement keeps the spans of the
-- statement calling it.
SET pg_tracing.sample_rate = 1.0;
SET pg_tracing.track_utility = off;

CREATE TABLE track_utility_off_test (a int);
CREATE FUNCTION utility_then_select() RETURNS int LANGUAGE plpgsql AS $$
BEGIN
    CREATE TEMP TABLE IF NOT EXISTS track_utility_off_temp (a int);
    PERFORM 1;
    RETURN 1;
END;
$$;
CREATE FUNCTION failing_utility() RETURNS int LANGUAGE plpgsql AS $$
BEGIN
    DROP TABLE track_utility_off_no_such_table;
    RETURN 1;
END;
$$;
-- Called with constant arguments, evaluated during planning
CREATE FUNCTION failing_in_planning() RETURNS int LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    RETURN failing_utility();
END;
$$;
CALL clean_spans();

-- Utility statement in a function called by a traced statement
SELECT utility_then_select();
SELECT span_type, span_operation, lvl FROM peek_ordered_spans;
CALL clean_spans();

-- A failing utility statement ends the spans of the statements calling it
-- with its error
SELECT failing_in_planning();
SELECT span_type, span_operation, sql_error_code, lvl FROM peek_ordered_spans;
CALL clean_spans();

-- Root utility statements following a traced statement of the same
-- transaction. The commit span of the transaction is kept. psql before 15
-- shows only the last result of a multi-statement query.
\set SHOW_ALL_RESULTS off
SELECT 1 AS before_do \; DO $$ BEGIN PERFORM 1; END $$;
SELECT 1, 2 AS before_explain \; EXPLAIN (COSTS OFF) SELECT 1;
INSERT INTO track_utility_off_test VALUES (1) \; SHOW pg_tracing.track_utility;
\set SHOW_ALL_RESULTS on
SELECT span_type, span_operation, lvl FROM peek_ordered_spans;
CALL clean_spans();

-- A root utility statement ends a transaction block. The commit span is a
-- child of the transaction block span.
SET pg_tracing.track_utility = on;
/*dddbs='postgres.db',traceparent='00-00000000000000000000000000000001-0000000000000001-01'*/ BEGIN;
SET LOCAL pg_tracing.track_utility = off;
INSERT INTO track_utility_off_test VALUES (2);
COMMIT;
SELECT span_type, span_operation, lvl FROM peek_ordered_spans;
CALL clean_spans();

-- Cleanup
DROP FUNCTION failing_in_planning;
DROP FUNCTION failing_utility;
DROP FUNCTION utility_then_select;
DROP TABLE track_utility_off_test;
CALL reset_settings();
