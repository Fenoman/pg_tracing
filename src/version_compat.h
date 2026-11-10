/*-------------------------------------------------------------------------
 *
 * src/version_compat.h
 *    Compatibility macros and functions for writing code agnostic to PostgreSQL versions
 *
 *-------------------------------------------------------------------------
 */

#ifndef VERSION_COMPAT_H
#define VERSION_COMPAT_H

#include "postgres.h"

#if (PG_VERSION_NUM < 150000)

#include "pg_prng.h"

typedef double Cardinality;

/*
 * Thin wrappers that convert strings to exactly 64-bit integers, matching our
 * definition of int64.  (For the naming, compare that POSIX has
 * strtoimax()/strtoumax() which return intmax_t/uintmax_t.)
 */
#if SIZEOF_LONG == 8
#define strtoi64(str, endptr, base) ((int64) strtol(str, endptr, base))
#define strtou64(str, endptr, base) ((uint64) strtoul(str, endptr, base))
#elif SIZEOF_LONG_LONG == 8
#define strtoi64(str, endptr, base) ((int64) strtoll(str, endptr, base))
#define strtou64(str, endptr, base) ((uint64) strtoull(str, endptr, base))
#else
#error "cannot find integer type of the same size as int64_t"
#endif

#endif

#if (PG_VERSION_NUM < 160000)

#include "utils/queryjumble.h"
#define NS_PER_S	INT64CONST(1000000000)

/* We need to explicitly declare _PG_init */
void
			_PG_init(void);

/* Functions that were introduced with PG 16 */
extern void *repalloc0(void *pointer, Size oldsize, Size size);
extern void *guc_malloc(int elevel, size_t size);

#else
#include "nodes/queryjumble.h"
#endif

#if (PG_VERSION_NUM < 170000)

#include "storage/backendid.h"
/*
 * Compatibility with changes introduced in
 * https://www.postgresql.org/message-id/8171f1aa-496f-46a6-afc3-c46fe7a9b407@iki.fi
 */

#define INVALID_PROC_NUMBER InvalidBackendId
#define MyProcNumber MyBackendId
#define ProcNumber BackendId
#define ParallelLeaderProcNumber ParallelLeaderBackendId

#endif

#if (PG_VERSION_NUM < 180000)

#define UINT64_HEX_PADDED_FORMAT  "%016" INT64_MODIFIER "x"
#define EXECUTOR_RUN(...) \
		if (prev_ExecutorRun) \
			prev_ExecutorRun(queryDesc, direction, count, execute_once); \
		else \
			standard_ExecutorRun(queryDesc, direction, count, execute_once);
#else

#define UINT64_HEX_PADDED_FORMAT  "%016" PRIx64
#define EXECUTOR_RUN(...) \
		if (prev_ExecutorRun) \
			prev_ExecutorRun(queryDesc, direction, count); \
		else \
			standard_ExecutorRun(queryDesc, direction, count);
#endif

/*
 * Compat: read the current backend's transaction ID from PGPROC.
 *
 * Some PostgreSQL-compatible distributions store PGPROC.xid as
 * pg_atomic_uint64 (8 bytes) instead of plain TransactionId (4 bytes).
 * We detect the field layout at compile time by comparing sizeof — the
 * atomic struct is always larger than the scalar.  The compiler
 * dead-code-eliminates the unused branch at any optimisation level;
 * the void * round-trip keeps both branches syntactically valid.
 */
#include "access/transam.h"
#include "storage/proc.h"

static inline TransactionId
pg_tracing_read_myproc_xid(void)
{
	void	   *xid_field = (void *) &MyProc->xid;

	if (sizeof(((PGPROC *) 0)->xid) == sizeof(TransactionId))
		return *(TransactionId *) xid_field;
	else
		return (TransactionId) pg_atomic_read_u64(
					(volatile pg_atomic_uint64 *) xid_field);
}

#define pg_tracing_myproc_has_valid_xid() \
	TransactionIdIsValid(pg_tracing_read_myproc_xid())

/*
 * Compat: report the current backend's query ID to pg_stat_activity.
 *
 * Postgres Pro 18 has no pgstat_report_query_id(). Its replacement,
 * pgstat_report_id(id, st_id, force), writes the ID to the PgBackendStatus
 * field st_id points to and otherwise behaves the same. The server's own
 * callers pass &MyBEEntry->st_query_id. The MyBEEntry check keeps that
 * address computation away from a NULL pointer.
 */
#include "utils/backend_status.h"

#if defined(PGPRO_VERSION_NUM) && (PG_VERSION_NUM >= 180000)
static inline void
pg_tracing_report_query_id(int64 query_id, bool force)
{
	if (MyBEEntry != NULL)
		pgstat_report_id(query_id, &MyBEEntry->st_query_id, force);
}
#else
#define pg_tracing_report_query_id(query_id, force) \
	pgstat_report_query_id(query_id, force)
#endif

#endif							/* VERSION_COMPAT_H */
