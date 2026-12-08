-- Reading spans with pg_tracing_consume_spans, pg_tracing_peek_spans or
-- pg_tracing_json_spans aborts the trace of the statement calling them.
-- Statements executed after them within the same root statement stay
-- untraced.
SET pg_tracing.sample_rate = 1.0;

CREATE FUNCTION consume_then_select() RETURNS int LANGUAGE plpgsql AS $$
BEGIN
    PERFORM count(*) FROM pg_tracing_consume_spans;
    RETURN (SELECT 1);
END;
$$;

CREATE FUNCTION consume_then_select_trigger() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    PERFORM count(*) FROM pg_tracing_consume_spans;
    PERFORM 1;
    RETURN NULL;
END;
$$;

CREATE TABLE consume_trigger_test (a int);
CREATE TRIGGER consume_trigger_test AFTER INSERT ON consume_trigger_test
    FOR EACH ROW EXECUTE FUNCTION consume_then_select_trigger();
CALL clean_spans();

-- Query after consume in a DO block
DO $$
BEGIN
    PERFORM count(*) FROM pg_tracing_consume_spans;
    PERFORM 1;
END;
$$;
SELECT count(*) FROM pg_tracing_peek_spans;

-- Utility statement after consume in a DO block
DO $$
BEGIN
    PERFORM count(*) FROM pg_tracing_consume_spans;
    CREATE TEMP TABLE consume_temp_test (a int);
    DROP TABLE consume_temp_test;
END;
$$;
SELECT count(*) FROM pg_tracing_peek_spans;

-- Query after peek and after json export in a DO block
DO $$
BEGIN
    PERFORM count(*) FROM pg_tracing_peek_spans;
    PERFORM 1;
END;
$$;
SELECT count(*) FROM pg_tracing_peek_spans;
DO $$
BEGIN
    PERFORM pg_tracing_json_spans();
    PERFORM 1;
END;
$$;
SELECT count(*) FROM pg_tracing_peek_spans;

-- Query after consume in a function called by a traced query
SELECT consume_then_select();
SELECT count(*) FROM pg_tracing_peek_spans;

-- Query after consume in an after trigger
INSERT INTO consume_trigger_test VALUES (1);
SELECT count(*) FROM pg_tracing_peek_spans;

-- Failing utility statement after consume in a DO block. The next root
-- statement is traced.
DO $$
BEGIN
    PERFORM count(*) FROM pg_tracing_consume_spans;
    DROP TABLE consume_no_such_table;
END;
$$;
SELECT 1 AS after_utility_error;
SELECT span_type, span_operation, lvl FROM peek_ordered_spans;
CALL clean_spans();

-- Tracing resumes with the next root statement of the transaction
BEGIN;
SELECT 1 AS before_consume;
DO $$
BEGIN
    PERFORM count(*) FROM pg_tracing_consume_spans;
    PERFORM 1;
END;
$$;
SELECT 2 AS after_consume;
COMMIT;
SELECT span_type, span_operation, lvl FROM peek_ordered_spans;
CALL clean_spans();

-- Functions evaluated while planning the root statement. Tracing restarts
-- when the root statement starts executing.
CREATE FUNCTION consume_then_select_stable() RETURNS int LANGUAGE plpgsql STABLE AS $$
BEGIN
    PERFORM count(*) FROM pg_tracing_consume_spans;
    RETURN (SELECT 1);
END;
$$;
CREATE FUNCTION consume_then_select_immutable() RETURNS int LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    PERFORM count(*) FROM pg_tracing_consume_spans;
    RETURN (SELECT 1);
END;
$$;
CREATE FUNCTION consume_then_raise_immutable() RETURNS int LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
    PERFORM count(*) FROM pg_tracing_consume_spans;
    RAISE EXCEPTION 'error after consume';
END;
$$;
SELECT count(*) FROM consume_trigger_test WHERE a = consume_then_select_stable();
SELECT consume_then_select_immutable() + 1;
SELECT consume_then_raise_immutable() + 1;
PREPARE consume_prepared(int) AS
    SELECT count(*) FROM consume_trigger_test WHERE a = consume_then_select_stable() + $1;
EXECUTE consume_prepared(0);
DEALLOCATE consume_prepared;
CALL clean_spans();

-- Cleanup
DROP TABLE consume_trigger_test;
DROP FUNCTION consume_then_raise_immutable;
DROP FUNCTION consume_then_select_immutable;
DROP FUNCTION consume_then_select_stable;
DROP FUNCTION consume_then_select_trigger;
DROP FUNCTION consume_then_select;
CALL reset_settings();
