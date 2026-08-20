/**
 * Transaction-scoped collector for everything that goes wrong during a South
 * Africa ID Number search.
 *
 * Entries are BUFFERED, not written where they are raised, for two reasons:
 *
 *   1. Apex forbids a callout once the transaction has issued its first DML.
 *      A holiday lookup that fails is logged and the search carries on, so an
 *      inline insert at that point would poison any later callout. Buffering
 *      keeps logging free of ordering rules - a catch block anywhere can log
 *      without knowing what the transaction still intends to do.
 *   2. One insert per transaction instead of one per failure keeps a bad day
 *      for the provider from consuming the DML statement limit.
 *
 * flush() is therefore mandatory, and belongs in a finally block at the top of
 * each entry point - SouthAfricaIdController.searchById() and the platform
 * event trigger both do this. An unflushed buffer is simply discarded when the
 * transaction ends.
 *
 * Logging never throws and never rethrows. Every public method swallows its
 * own faults, because a failure to record a problem must not replace the
 * problem the caller was already handling.
 *
 * Typical use:
 *
 *   ExceptionLogger.startRequest(correlationId);
 *   try {
 *       ...
 *   } catch (Exception ex) {
 *       ExceptionLogger.log(
 *           ExceptionLogger.entry(ExceptionLogger.CATEGORY_DML)
 *               .source('SouthAfricaIdService', 'insertFirstSearch')
 *               .thrown(ex)
 *       );
 *   } finally {
 *       ExceptionLogger.flush();
 *   }
 *
 * @see ExceptionLogEntry
 * @see Exception_Log__c
 */
public without sharing class ExceptionLogger {
    // Mirrors the restricted picklist on Exception_Log__c.Category__c. The two
    // must be changed together; a value not in the picklist fails the insert.
    public static final String CATEGORY_VALIDATION = 'Validation';
    public static final String CATEGORY_CALLOUT = 'Callout';
    public static final String CATEGORY_PARSING = 'Parsing';
    public static final String CATEGORY_TRANSFORMATION = 'Data Transformation';
    public static final String CATEGORY_DML = 'DML';
    public static final String CATEGORY_QUERY = 'Query';
    public static final String CATEGORY_CONFIGURATION = 'Configuration';
    public static final String CATEGORY_PLATFORM_EVENT = 'Platform Event';
    public static final String CATEGORY_UNEXPECTED = 'Unexpected';

    // Mirrors Exception_Log__c.Severity__c.
    public static final String SEVERITY_INFO = 'Info';
    public static final String SEVERITY_WARNING = 'Warning';
    public static final String SEVERITY_ERROR = 'Error';
    public static final String SEVERITY_CRITICAL = 'Critical';

    /**
     * Ceiling on buffered entries.
     *
     * A loop that logs on every iteration would otherwise be able to reach the
     * 10,000 row DML limit and take the whole transaction down - the opposite
     * of what a logger is for. Overflow is counted and reported on the last
     * entry rather than silently dropped.
     */
    @TestVisible
    private static final Integer MAX_ENTRIES = 100;

    private static final List<Exception_Log__c> BUFFER = new List<Exception_Log__c>();

    /** Number of entries rejected by the MAX_ENTRIES ceiling. */
    private static Integer suppressedCount = 0;

    /** Stamped onto every entry raised after startRequest(). */
    private static String requestCorrelationId;

    /** Stamped onto every entry raised after setIdHash(). */
    private static String requestIdHash;

    /**
     * Opens a logging scope for one user request.
     *
     * Holds the correlation id statically so the layers below the controller -
     * the decoder, the holiday client, the persistence service - can log
     * without having the id threaded through their signatures. They have no
     * business knowing about it otherwise.
     *
     * @param correlationId the per-request UUID minted by the controller
     */
    public static void startRequest(String correlationId) {
        requestCorrelationId = correlationId;
        requestIdHash = null;
        suppressedCount = 0;
    }

    /**
     * Attaches the hashed identifier to every subsequent entry in this
     * transaction, so log lines can be grouped by which ID was searched.
     *
     * Takes the HMAC hash, never the raw number - see SouthAfricaIdService.hashId.
     *
     * @param idHash 64-character hex hash, or null to clear
     */
    public static void setIdHash(String idHash) {
        requestIdHash = idHash;
    }

    /**
     * Starts a new entry, pre-stamped with the current request context.
     *
     * @param category one of the CATEGORY_* constants
     * @return a builder; pass it to log() when populated
     */
    public static ExceptionLogEntry entry(String category) {
        return new ExceptionLogEntry(category)
            .correlationId(requestCorrelationId)
            .idHash(requestIdHash);
    }

    /**
     * Buffers a populated entry.
     *
     * @param logEntry builder from entry(); null is ignored
     */
    public static void log(ExceptionLogEntry logEntry) {
        if (logEntry == null) {
            return;
        }

        try {
            if (BUFFER.size() >= MAX_ENTRIES) {
                // Keep counting so the volume is visible even though the
                // detail of each further failure is not.
                suppressedCount++;
                return;
            }

            BUFFER.add(logEntry.toRecord());
        } catch (Exception ex) {
            // Nothing else to do: the diagnostic is lost, but the caller's own
            // error path must continue. The debug log is the last resort.
            System.debug(
                LoggingLevel.ERROR,
                'ExceptionLogger.log failed: ' + ex.getMessage()
            );
        }
    }

    /**
     * Convenience wrapper for the common shape - catch, describe, buffer.
     *
     * @param category    one of the CATEGORY_* constants
     * @param className   class that caught the exception
     * @param methodName  method that caught it
     * @param ex          the caught exception
     */
    public static void logException(
        String category,
        String className,
        String methodName,
        Exception ex
    ) {
        log(
            entry(category)
                .source(className, methodName)
                .thrown(ex)
        );
    }

    /**
     * Writes everything buffered so far and empties the buffer.
     *
     * Partial success is deliberate: allOrNone = false means one malformed row
     * cannot discard the rest of the batch. Failures are reported to the debug
     * log and go no further - a logging insert that fails (a guest without
     * Create on the object, say) must not surface to the user as the error.
     *
     * Safe to call when nothing was logged, and safe to call twice.
     */
    public static void flush() {
        if (BUFFER.isEmpty()) {
            return;
        }

        // Detached and cleared BEFORE the insert, so a throwing flush cannot
        // leave the same rows queued for a second attempt later in the
        // transaction that would fail exactly the same way.
        List<Exception_Log__c> pending = BUFFER.clone();
        BUFFER.clear();

        if (suppressedCount > 0) {
            noteSuppressed(pending);
        }

        try {
            List<Database.SaveResult> results = Database.insert(pending, false);
            reportFailures(results);
        } catch (Exception ex) {
            // Reached when the running user cannot create the object at all,
            // which Apex raises as a whole-statement failure rather than as
            // per-row SaveResults.
            System.debug(
                LoggingLevel.ERROR,
                'ExceptionLogger.flush could not write ' + pending.size() +
                ' entries: ' + ex.getMessage()
            );
        }
    }

    /**
     * Records the overflow on the newest buffered row, which is the one an
     * investigator reads first.
     */
    private static void noteSuppressed(List<Exception_Log__c> pending) {
        Exception_Log__c last = pending[pending.size() - 1];
        last.Context__c =
            '{"suppressedEntries":' + suppressedCount + '}\n' +
            (last.Context__c == null ? '' : last.Context__c);
        suppressedCount = 0;
    }

    /** Sends any per-row insert failure to the debug log. */
    private static void reportFailures(List<Database.SaveResult> results) {
        for (Database.SaveResult sr : results) {
            if (sr.isSuccess()) {
                continue;
            }
            for (Database.Error err : sr.getErrors()) {
                System.debug(
                    LoggingLevel.ERROR,
                    'ExceptionLogger could not write an entry: ' +
                    err.getStatusCode() + ' ' + err.getMessage()
                );
            }
        }
    }

    /** Buffered but not yet written. Test seam only. */
    @TestVisible
    private static List<Exception_Log__c> pendingEntries() {
        return BUFFER;
    }
}