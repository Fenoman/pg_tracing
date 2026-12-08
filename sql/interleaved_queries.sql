-- Queries at the same nested level can run interleaved. The query of a cursor
-- runs in several fetches while other statements run. A set-returning SQL
-- function runs its query one row at a time while the other functions of the
-- target list run. The end of each of those statements drops the traced
-- planstates of the interleaved query.
--
-- As for DECLARE CURSOR, the SELECT query of a cursor generates no spans from
-- planstate: there is no SeqScan span. The statements run while the cursor
-- is open, including those called by the query of the cursor, keep their
-- spans from planstate.
SET pg_tracing.sample_rate = 1.0;
SET enable_nestloop = off;
SET enable_mergejoin = off;

CREATE TABLE interleaved_test AS SELECT generate_series(1, 3) AS a;
CREATE TABLE interleaved_deferred (a int);
CREATE TABLE interleaved_parted (k int, a int) PARTITION BY LIST (k);
CREATE TABLE interleaved_parted_1 PARTITION OF interleaved_parted FOR VALUES IN (1);
CREATE TABLE interleaved_parted_2 PARTITION OF interleaved_parted FOR VALUES IN (2);
INSERT INTO interleaved_parted VALUES (1, 1), (2, 2);
CREATE TABLE interleaved_ruled (a int);
INSERT INTO interleaved_ruled VALUES (1);
CREATE TABLE interleaved_ruled_log (a int);
CREATE RULE interleaved_ruled_also AS ON UPDATE TO interleaved_ruled
    DO ALSO INSERT INTO interleaved_ruled_log VALUES (new.a);
CREATE FUNCTION cursor_inner(v int) RETURNS int LANGUAGE plpgsql AS $$
BEGIN
    RETURN (SELECT v + 1);
END;
$$;
CREATE FUNCTION cursor_for_loop() RETURNS int LANGUAGE plpgsql AS $$
DECLARE
    r record;
    total int := 0;
BEGIN
    FOR r IN SELECT cursor_inner(a) AS b FROM interleaved_test LOOP
        PERFORM 1;
        total := total + r.b;
    END LOOP;
    RETURN total;
END;
$$;
CREATE FUNCTION cursor_fetch_then_close() RETURNS int LANGUAGE plpgsql AS $$
DECLARE
    c refcursor;
    v int;
BEGIN
    OPEN c FOR SELECT a FROM interleaved_test WHERE a = 1;
    FETCH c INTO v;
    PERFORM 1;
    CLOSE c;
    RETURN v;
END;
$$;
CREATE FUNCTION cursor_left_open() RETURNS int LANGUAGE plpgsql AS $$
DECLARE
    c refcursor;
    v int;
BEGIN
    OPEN c FOR SELECT a FROM interleaved_test WHERE a = 1;
    FETCH c INTO v;
    RETURN v;
END;
$$;
CREATE FUNCTION cursor_deferred_trigger() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    r record;
BEGIN
    FOR r IN SELECT a FROM interleaved_test LOOP
        PERFORM 1;
    END LOOP;
    RETURN NULL;
END;
$$;
CREATE CONSTRAINT TRIGGER interleaved_deferred_trigger
    AFTER INSERT ON interleaved_deferred DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION cursor_deferred_trigger();
CREATE FUNCTION cursor_stable_key() RETURNS int LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN (SELECT 1);
END;
$$;
CREATE FUNCTION cursor_pruned_at_start() RETURNS int LANGUAGE plpgsql AS $$
DECLARE
    r record;
    total int := 0;
BEGIN
    FOR r IN SELECT a FROM interleaved_parted WHERE k = cursor_stable_key() LOOP
        total := total + r.a;
    END LOOP;
    RETURN total;
END;
$$;
CREATE FUNCTION cursor_update_returning() RETURNS int LANGUAGE plpgsql AS $$
DECLARE
    r record;
    total int := 0;
BEGIN
    FOR r IN UPDATE interleaved_ruled SET a = a + 1 RETURNING a LOOP
        PERFORM 1;
        total := total + r.a;
    END LOOP;
    RETURN total;
END;
$$;
CREATE FUNCTION interleaved_srf() RETURNS SETOF int LANGUAGE sql AS $$
    SELECT x.a + (SELECT count(*) FROM interleaved_test z WHERE z.a = x.a)::int
    FROM interleaved_test x JOIN interleaved_test y ON x.a = y.a
    WHERE x.a > (SELECT 1)
$$;
CREATE FUNCTION cursor_failed_between_fetches() RETURNS int LANGUAGE plpgsql AS $$
DECLARE
    c refcursor;
    v int;
BEGIN
    OPEN c FOR SELECT interleaved_srf();
    FETCH c INTO v;
    BEGIN
        PERFORM 1 / (a - 1) FROM interleaved_test;
    EXCEPTION WHEN division_by_zero THEN
        NULL;
    END;
    CLOSE c;
    RETURN v;
END;
$$;
CREATE FUNCTION srf_stopped_by_limit() RETURNS int LANGUAGE plpgsql AS $$
BEGIN
    PERFORM interleaved_srf() LIMIT 1;
    PERFORM interleaved_srf() LIMIT 1;
    PERFORM 1;
    RETURN 1;
END;
$$;
CALL clean_spans();
SELECT pg_tracing_reset();
CALL clean_spans();

-- FOR loop over a query. The last fetch finds the portal at its end and runs
-- no plan node.
SELECT cursor_for_loop();
SELECT span_type, count(*) FROM pg_tracing_peek_spans
    WHERE span_type NOT IN ('Select query', 'Planner', 'ExecutorRun', 'ExecutorFinish', 'TransactionCommit')
    GROUP BY span_type ORDER BY span_type;
CALL clean_spans();

-- A statement runs between the only fetch and the close of the cursor
SELECT cursor_fetch_then_close();
SELECT span_type, count(*) FROM pg_tracing_peek_spans
    WHERE span_type NOT IN ('Select query', 'Planner', 'ExecutorRun', 'ExecutorFinish', 'TransactionCommit')
    GROUP BY span_type ORDER BY span_type;
CALL clean_spans();

-- The cursor is closed at the commit, after the end of the statement that
-- opened it
SELECT cursor_left_open();
SELECT span_type, count(*) FROM pg_tracing_peek_spans
    WHERE span_type NOT IN ('Select query', 'Planner', 'ExecutorRun', 'ExecutorFinish', 'TransactionCommit')
    GROUP BY span_type ORDER BY span_type;
CALL clean_spans();

-- A deferred trigger runs the FOR loop at the commit, outside of any traced
-- statement
INSERT INTO interleaved_deferred VALUES (1);
SELECT span_type, count(*) FROM pg_tracing_peek_spans
    WHERE span_type NOT IN ('Select query', 'Insert query', 'Planner', 'ExecutorRun', 'ExecutorFinish', 'TransactionCommit')
    GROUP BY span_type ORDER BY span_type;
CALL clean_spans();

-- Partition pruning calls a function while the executor of the cursor starts.
-- The statement of the function keeps its spans from planstate, there is one
-- InitPlan span per call.
SELECT cursor_pruned_at_start();
SELECT span_type, count(*) FROM pg_tracing_peek_spans
    WHERE span_type NOT IN ('Select query', 'Planner', 'ExecutorRun', 'ExecutorFinish', 'TransactionCommit')
    GROUP BY span_type ORDER BY span_type;
CALL clean_spans();

-- A FOR loop over UPDATE RETURNING runs the UPDATE and the INSERT of the rule
-- to completion at the first fetch. Both keep their spans from planstate.
SELECT cursor_update_returning();
SELECT span_type, count(*) FROM pg_tracing_peek_spans
    WHERE span_type NOT IN ('Select query', 'Update query', 'Planner', 'ExecutorRun', 'ExecutorFinish', 'TransactionCommit')
    GROUP BY span_type ORDER BY span_type;
CALL clean_spans();

-- The set-returning SQL function runs its query one row at a time, and the
-- statement of cursor_inner ends between two rows. The build side of the hash
-- join, the InitPlan and the SubPlan run before the last call of the function
-- and still generate spans.
SELECT interleaved_srf(), cursor_inner(1);
SELECT span_type, count(*) FROM pg_tracing_peek_spans
    WHERE span_type NOT IN ('Select query', 'Planner', 'ExecutorRun', 'ExecutorFinish', 'TransactionCommit')
    GROUP BY span_type ORDER BY span_type;
CALL clean_spans();

-- A statement fails between two fetches of a cursor over the set-returning
-- SQL function. The nodes of the query of the function that ran only at the
-- first fetch start at the start of the failed statement and end no earlier.
SELECT cursor_failed_between_fetches();
SELECT count(*) FILTER (WHERE span_end < span_start) AS ends_before_start
    FROM pg_tracing_peek_spans;
CALL clean_spans();

-- A LIMIT stops the set-returning SQL function before its last row. Its query
-- ends while the executor of the PERFORM shuts down and gets a second span, one
-- nested level below the PERFORM. The next statements of the PL/pgSQL function
-- stay at the level of the PERFORM.
SELECT srf_stopped_by_limit();
SELECT span_type, left(span_operation, 33) AS span_operation, lvl FROM peek_ordered_spans
    WHERE span_type IN ('Select query', 'ExecutorRun', 'ExecutorFinish', 'TransactionCommit');
CALL clean_spans();

-- No span was dropped
SELECT dropped_traces, dropped_spans FROM pg_tracing_info();

-- Cleanup
DROP FUNCTION srf_stopped_by_limit;
DROP FUNCTION cursor_failed_between_fetches;
DROP FUNCTION interleaved_srf;
DROP FUNCTION cursor_update_returning;
DROP FUNCTION cursor_pruned_at_start;
DROP FUNCTION cursor_stable_key;
DROP TABLE interleaved_deferred;
DROP FUNCTION cursor_deferred_trigger;
DROP FUNCTION cursor_left_open;
DROP FUNCTION cursor_fetch_then_close;
DROP FUNCTION cursor_for_loop;
DROP FUNCTION cursor_inner;
DROP TABLE interleaved_ruled;
DROP TABLE interleaved_ruled_log;
DROP TABLE interleaved_parted;
DROP TABLE interleaved_test;
RESET enable_nestloop;
RESET enable_mergejoin;
CALL reset_settings();
