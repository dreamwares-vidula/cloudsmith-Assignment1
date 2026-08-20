/**
 * Fluent builder for one Exception_Log__c row.
 *
 * Exists so a catch block can describe a failure in one readable statement
 * instead of assigning a dozen fields, and so every caller gets the same
 * safety treatment applied on the way out:
 *
 *   - every text value is clipped to the field length, because an oversized
 *     value would fail the insert and the diagnostic would be lost silently
 *   - free text is scrubbed of anything shaped like an SA ID number, because
 *     a DmlException message can echo the value of the field it rejected and
 *     South_Africa_ID_Number__c is exactly such a field
 *   - a callout endpoint is stripped of its query string, which is where the
 *     Calendarific API key lives
 *
 * Nothing here throws. toRecord() runs inside someone else's error path, so a
 * logging fault must never become the failure the user sees.
 *
 * @see ExceptionLogger
 */
public without sharing class ExceptionLogEntry {
    /**
     * Any run of 13 or more digits. The redaction is deliberately blunt: a
     * false positive costs a slightly less readable log line, a false negative
     * puts a national identifier in a table support staff can read.
     */
    private static final Pattern ID_LIKE = Pattern.compile('\\d{13,}');

    private static final String REDACTED = '[REDACTED-ID]';

    /** Field length limits, enforced here rather than trusted from callers. */
    private static final Integer LEN_UUID = 36;
    private static final Integer LEN_HASH = 64;
    private static final Integer LEN_SHORT = 50;
    private static final Integer LEN_TYPE = 100;
    private static final Integer LEN_LONG = 255;
    private static final Integer LEN_TEXTAREA = 32768;

    /** The row under construction. Handed out, not copied, by toRecord(). */
    private final Exception_Log__c row;

    /** Accumulated diagnostic values, serialised into Context__c at the end. */
    private final Map<String, Object> contextValues = new Map<String, Object>();

    /**
     * @param category one of the ExceptionLogger.CATEGORY_* constants
     */
    public ExceptionLogEntry(String category) {
        this.row = new Exception_Log__c(
            Category__c = category,
            Severity__c = ExceptionLogger.SEVERITY_ERROR,
            // Capture time, not insert time - entries are buffered and written
            // together once the transaction is done with its callouts.
            Logged_At__c = System.now()
        );
        stampEnvironment();
    }

    /** Overrides the default Error severity. */
    public ExceptionLogEntry severity(String severity) {
        row.Severity__c = severity;
        return this;
    }

    /** Where the failure was caught. */
    public ExceptionLogEntry source(String className, String methodName) {
        row.Source_Class__c = clip(className, LEN_LONG);
        row.Source_Method__c = clip(methodName, LEN_LONG);
        return this;
    }

    /** Short internal reason code: CONFIG, JSON, DML, CHECKSUM and so on. */
    public ExceptionLogEntry code(String errorCode) {
        row.Error_Code__c = clip(errorCode, LEN_SHORT);
        return this;
    }

    /**
     * Records the caught exception: type, message, line and stack trace, plus
     * the chained cause when there is one.
     *
     * A SouthAfricaIdException also carries its own errorCode and vetted
     * userMessage, and those are lifted onto the row so the caller does not
     * have to repeat them. Values already set explicitly win, because the
     * caller knows more about the call site than the exception does.
     */
    public ExceptionLogEntry thrown(Exception ex) {
        if (ex == null) {
            return this;
        }

        row.Exception_Type__c = clip(ex.getTypeName(), LEN_TYPE);
        row.Line_Number__c = ex.getLineNumber();
        row.Message__c = clip(scrub(ex.getMessage()), LEN_TEXTAREA);
        row.Stack_Trace__c = clip(scrub(ex.getStackTraceString()), LEN_TEXTAREA);

        if (ex instanceof SouthAfricaIdException) {
            SouthAfricaIdException appEx = (SouthAfricaIdException) ex;
            if (row.Error_Code__c == null) {
                row.Error_Code__c = clip(appEx.errorCode, LEN_SHORT);
            }
            if (row.User_Message__c == null) {
                row.User_Message__c = clip(appEx.userMessage, LEN_LONG);
            }
        }

        // A wrapper is usually the uninteresting half of a rethrow, so the
        // original is kept alongside it rather than replacing it.
        Exception cause = ex.getCause();
        if (cause != null) {
            context('causeType', cause.getTypeName());
            context('causeMessage', scrub(cause.getMessage()));
        }

        return this;
    }

    /**
     * A failure with no Apex exception behind it - a validation rule that
     * returned false, or a provider answering 500 without anything throwing.
     */
    public ExceptionLogEntry message(String text) {
        row.Message__c = clip(scrub(text), LEN_TEXTAREA);
        return this;
    }

    /** The display-safe text the visitor was shown for this failure. */
    public ExceptionLogEntry userMessage(String text) {
        row.User_Message__c = clip(text, LEN_LONG);
        return this;
    }

    /** Ties the row to a request. Normally stamped by ExceptionLogger. */
    public ExceptionLogEntry correlationId(String value) {
        row.Correlation_Id__c = clip(value, LEN_UUID);
        return this;
    }

    /** The hashed identifier only; the raw number must never be passed here. */
    public ExceptionLogEntry idHash(String value) {
        row.SA_ID_Hash__c = clip(value, LEN_HASH);
        return this;
    }

    /** Outbound URL. The query string is dropped - it carries the API key. */
    public ExceptionLogEntry endpoint(String url) {
        row.Endpoint__c = url == null
            ? null
            : clip(url.substringBefore('?'), LEN_LONG);
        return this;
    }

    /** Provider status for a completed callout; leave unset if none landed. */
    public ExceptionLogEntry httpStatus(Integer statusCode) {
        row.HTTP_Status_Code__c = statusCode;
        return this;
    }

    /** Adds one diagnostic value to the JSON bag written to Context__c. */
    public ExceptionLogEntry context(String key, Object value) {
        if (String.isNotBlank(key)) {
            contextValues.put(key, value);
        }
        return this;
    }

    /** Bulk form of context(); a null map is ignored. */
    public ExceptionLogEntry context(Map<String, Object> values) {
        if (values != null) {
            contextValues.putAll(values);
        }
        return this;
    }

    /**
     * Finishes the row. Safe to call more than once.
     *
     * @return the record to insert; never null
     */
    public Exception_Log__c toRecord() {
        if (!contextValues.isEmpty()) {
            row.Context__c = clip(scrub(serializeContext()), LEN_TEXTAREA);
        }
        return row;
    }

    /**
     * Records who and what was running.
     *
     * Quiddity is the useful half: it separates a guest-facing AURA failure
     * from one raised inside the platform event trigger, which are diagnosed
     * and fixed in completely different places.
     */
    private void stampEnvironment() {
        row.Running_User__c = clip(UserInfo.getUserName(), LEN_LONG);

        Request req = Request.getCurrent();
        if (req != null) {
            row.Request_Id__c = clip(req.getRequestId(), LEN_SHORT);
            row.Execution_Context__c = clip(
                String.valueOf(req.getQuiddity()),
                LEN_SHORT
            );
        }
    }

    /**
     * JSON for the context bag, degrading to a plain toString() rather than
     * throwing if a caller passed something JSON cannot serialise.
     */
    private String serializeContext() {
        try {
            return JSON.serializePretty(contextValues);
        } catch (Exception ex) {
            return String.valueOf(contextValues);
        }
    }

    /** Replaces anything shaped like an SA ID number. Null-safe. */
    @TestVisible
    private static String scrub(String value) {
        if (String.isBlank(value)) {
            return value;
        }
        return ID_LIKE.matcher(value).replaceAll(REDACTED);
    }

    /** Truncates to the field length. Null-safe. */
    private static String clip(String value, Integer maxLength) {
        return value == null || value.length() <= maxLength
            ? value
            : value.left(maxLength);
    }
}