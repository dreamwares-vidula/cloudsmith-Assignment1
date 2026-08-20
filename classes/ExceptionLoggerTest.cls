/**
 * Tests for the exception logging framework.
 *
 * The emphasis is on the guarantees the rest of the codebase relies on, since
 * every caller of this framework is already inside its own error path and
 * cannot check the outcome: that nothing is written before flush(), that a
 * flush writes exactly once, that oversized and ID-shaped values cannot fail
 * the insert or leak, and that a runaway caller cannot exhaust the DML limits.
 *
 * @see ExceptionLogger
 * @see ExceptionLogEntry
 */
@IsTest
private class ExceptionLoggerTest {
    /**
     * A 13-digit value shaped like an SA ID number. Used only to prove the
     * scrubbing works, so it is never validated or decoded here.
     */
    private static final String ID_SHAPED = '9001015800086';

    @IsTest
    static void logBuffersUntilFlush() {
        ExceptionLogger.startRequest('corr-buffer');

        Test.startTest();
        ExceptionLogger.log(
            ExceptionLogger.entry(ExceptionLogger.CATEGORY_DML)
                .source('SomeClass', 'someMethod')
                .message('something failed')
        );

        // The whole point of the design: a callout is still legal here.
        System.assertEquals(
            0,
            [SELECT COUNT() FROM Exception_Log__c],
            'log() must not issue DML - it would block any later callout'
        );
        System.assertEquals(
            1,
            ExceptionLogger.pendingEntries().size(),
            'entry should be waiting in the buffer'
        );

        ExceptionLogger.flush();
        Test.stopTest();

        List<Exception_Log__c> written = [
            SELECT Category__c, Severity__c, Source_Class__c, Source_Method__c,
                   Message__c, Correlation_Id__c, Running_User__c, Logged_At__c
            FROM Exception_Log__c
        ];

        System.assertEquals(1, written.size(), 'flush should write the entry');
        System.assertEquals(ExceptionLogger.CATEGORY_DML, written[0].Category__c);
        System.assertEquals(
            ExceptionLogger.SEVERITY_ERROR,
            written[0].Severity__c,
            'Error is the default severity'
        );
        System.assertEquals('SomeClass', written[0].Source_Class__c);
        System.assertEquals('someMethod', written[0].Source_Method__c);
        System.assertEquals('something failed', written[0].Message__c);
        System.assertEquals('corr-buffer', written[0].Correlation_Id__c);
        System.assertEquals(UserInfo.getUserName(), written[0].Running_User__c);
        System.assertNotEquals(null, written[0].Logged_At__c);
    }

    @IsTest
    static void flushIsIdempotentAndEmptiesTheBuffer() {
        ExceptionLogger.startRequest('corr-twice');
        ExceptionLogger.log(
            ExceptionLogger.entry(ExceptionLogger.CATEGORY_QUERY).message('once')
        );

        Test.startTest();
        ExceptionLogger.flush();
        ExceptionLogger.flush();
        Test.stopTest();

        System.assertEquals(
            1,
            [SELECT COUNT() FROM Exception_Log__c],
            'a second flush must not duplicate the entry'
        );
        System.assertEquals(
            0,
            ExceptionLogger.pendingEntries().size(),
            'flush should leave the buffer empty'
        );
    }

    @IsTest
    static void flushWithNothingBufferedIsANoOp() {
        ExceptionLogger.startRequest('corr-empty');

        Test.startTest();
        ExceptionLogger.flush();
        Test.stopTest();

        System.assertEquals(0, [SELECT COUNT() FROM Exception_Log__c]);
    }

    @IsTest
    static void thrownLiftsCodeAndUserMessageFromApplicationException() {
        ExceptionLogger.startRequest('corr-thrown');

        Test.startTest();
        try {
            throw new SouthAfricaIdException('CONFIG', 'Please try again later.');
        } catch (SouthAfricaIdException ex) {
            ExceptionLogger.logException(
                ExceptionLogger.CATEGORY_CONFIGURATION,
                'CalendarificService',
                'apiKey',
                ex
            );
        }
        ExceptionLogger.flush();
        Test.stopTest();

        Exception_Log__c written = [
            SELECT Error_Code__c, User_Message__c, Exception_Type__c,
                   Line_Number__c, Stack_Trace__c
            FROM Exception_Log__c
            LIMIT 1
        ];

        System.assertEquals('CONFIG', written.Error_Code__c);
        System.assertEquals('Please try again later.', written.User_Message__c);
        System.assertEquals('SouthAfricaIdException', written.Exception_Type__c);
        System.assertNotEquals(null, written.Line_Number__c);
        System.assertNotEquals(null, written.Stack_Trace__c);
    }

    @IsTest
    static void idShapedDigitsAreScrubbedFromFreeText() {
        // Exactly what a DmlException echoing South_Africa_ID_Number__c would
        // put in front of us.
        String leaky =
            'INVALID_FIELD: value ' + ID_SHAPED +
            ' is not valid for South_Africa_ID_Number__c';

        ExceptionLogger.startRequest('corr-scrub');
        ExceptionLogger.log(
            ExceptionLogger.entry(ExceptionLogger.CATEGORY_DML)
                .message(leaky)
                .context('note', 'also ' + ID_SHAPED + ' here')
        );

        Test.startTest();
        ExceptionLogger.flush();
        Test.stopTest();

        Exception_Log__c written = [
            SELECT Message__c, Context__c FROM Exception_Log__c LIMIT 1
        ];

        System.assert(
            !written.Message__c.contains(ID_SHAPED),
            'the raw ID number must never reach the log'
        );
        System.assert(
            written.Message__c.contains('[REDACTED-ID]'),
            'the redaction marker should show where the number was'
        );
        System.assert(
            written.Message__c.contains('South_Africa_ID_Number__c'),
            'the rest of the message must survive scrubbing'
        );
        System.assert(
            !written.Context__c.contains(ID_SHAPED),
            'context values are scrubbed too'
        );
    }

    @IsTest
    static void shortDigitRunsAreLeftAlone() {
        // A four-digit year or a three-digit status code must stay readable.
        System.assertEquals(
            'holiday year 2026 status 500',
            ExceptionLogEntry.scrub('holiday year 2026 status 500')
        );
        System.assertEquals(null, ExceptionLogEntry.scrub(null));
    }

    @IsTest
    static void endpointDropsTheQueryStringCarryingTheApiKey() {
        ExceptionLogger.startRequest('corr-endpoint');
        ExceptionLogger.log(
            ExceptionLogger.entry(ExceptionLogger.CATEGORY_CALLOUT)
                .endpoint(
                    'https://calendarific.com/api/v2/holidays' +
                    '?api_key=super-secret&country=ZA'
                )
                .httpStatus(500)
        );

        Test.startTest();
        ExceptionLogger.flush();
        Test.stopTest();

        Exception_Log__c written = [
            SELECT Endpoint__c, HTTP_Status_Code__c
            FROM Exception_Log__c
            LIMIT 1
        ];

        System.assertEquals(
            'https://calendarific.com/api/v2/holidays',
            written.Endpoint__c,
            'the API key must not be stored'
        );
        System.assertEquals(500, written.HTTP_Status_Code__c);
    }

    @IsTest
    static void oversizedValuesAreTruncatedRatherThanFailingTheInsert() {
        ExceptionLogger.startRequest('corr-long');
        ExceptionLogger.log(
            ExceptionLogger.entry(ExceptionLogger.CATEGORY_PARSING)
                // 400 characters into a 255-character field.
                .userMessage('x'.repeat(400))
                .code('y'.repeat(120))
        );

        Test.startTest();
        ExceptionLogger.flush();
        Test.stopTest();

        Exception_Log__c written = [
            SELECT User_Message__c, Error_Code__c
            FROM Exception_Log__c
            LIMIT 1
        ];

        System.assertEquals(255, written.User_Message__c.length());
        System.assertEquals(50, written.Error_Code__c.length());
    }

    @IsTest
    static void requestScopeStampsCorrelationIdAndHashOnLaterEntries() {
        ExceptionLogger.startRequest('corr-scope');
        ExceptionLogger.log(
            ExceptionLogger.entry(ExceptionLogger.CATEGORY_VALIDATION)
                .message('before the hash is known')
        );

        ExceptionLogger.setIdHash('a'.repeat(64));
        ExceptionLogger.log(
            ExceptionLogger.entry(ExceptionLogger.CATEGORY_DML)
                .message('after the hash is known')
        );

        Test.startTest();
        ExceptionLogger.flush();
        Test.stopTest();

        Map<String, Exception_Log__c> byCategory =
            new Map<String, Exception_Log__c>();

        for (Exception_Log__c row : [
            SELECT Category__c, Correlation_Id__c, SA_ID_Hash__c
            FROM Exception_Log__c
        ]) {
            byCategory.put(row.Category__c, row);
        }

        System.assertEquals(2, byCategory.size());
        System.assertEquals(
            'corr-scope',
            byCategory.get(ExceptionLogger.CATEGORY_VALIDATION).Correlation_Id__c
        );
        System.assertEquals(
            null,
            byCategory.get(ExceptionLogger.CATEGORY_VALIDATION).SA_ID_Hash__c,
            'entries raised before the hash is known carry no hash'
        );
        System.assertEquals(
            'a'.repeat(64),
            byCategory.get(ExceptionLogger.CATEGORY_DML).SA_ID_Hash__c
        );
    }

    @IsTest
    static void runawayLoggingIsCappedAndTheOverflowIsCounted() {
        ExceptionLogger.startRequest('corr-flood');

        Integer attempted = ExceptionLogger.MAX_ENTRIES + 5;

        for (Integer i = 0; i < attempted; i++) {
            ExceptionLogger.log(
                ExceptionLogger.entry(ExceptionLogger.CATEGORY_UNEXPECTED)
                    .message('failure ' + i)
            );
        }

        Test.startTest();
        ExceptionLogger.flush();
        Test.stopTest();

        System.assertEquals(
            ExceptionLogger.MAX_ENTRIES,
            [SELECT COUNT() FROM Exception_Log__c],
            'the ceiling protects the transaction DML limit'
        );

        // The newest surviving entry carries the count of what was dropped.
        // Scanned in Apex rather than filtered in SOQL - Context__c is a long
        // text area, which cannot appear in a WHERE clause.
        Boolean overflowRecorded = false;

        for (Exception_Log__c row : [SELECT Context__c FROM Exception_Log__c]) {
            if (
                row.Context__c != null &&
                row.Context__c.contains('"suppressedEntries":5')
            ) {
                overflowRecorded = true;
            }
        }

        System.assert(
            overflowRecorded,
            'the volume that was dropped must still be visible'
        );
    }

    @IsTest
    static void nullEntryIsIgnored() {
        ExceptionLogger.startRequest('corr-null');

        Test.startTest();
        ExceptionLogger.log(null);
        ExceptionLogger.flush();
        Test.stopTest();

        System.assertEquals(0, [SELECT COUNT() FROM Exception_Log__c]);
    }

    @IsTest
    static void rejectedIdNumberIsLoggedAsAWarningWithoutTheNumber() {
        Test.startTest();
        SouthAfricaIdSearchResult result =
            SouthAfricaIdController.searchById('12345');
        Test.stopTest();

        System.assertEquals(false, result.success);

        Exception_Log__c written = [
            SELECT Category__c, Severity__c, Error_Code__c, Correlation_Id__c,
                   User_Message__c, Context__c, Message__c
            FROM Exception_Log__c
            LIMIT 1
        ];

        System.assertEquals(
            ExceptionLogger.CATEGORY_VALIDATION,
            written.Category__c
        );
        System.assertEquals(
            ExceptionLogger.SEVERITY_WARNING,
            written.Severity__c,
            'a mistyped number is expected, not a fault'
        );
        System.assertEquals('LENGTH', written.Error_Code__c);
        System.assertEquals(
            result.correlationId,
            written.Correlation_Id__c,
            'the id the visitor was given must resolve to this row'
        );
        System.assertEquals(result.userMessage, written.User_Message__c);
        System.assert(
            written.Context__c.contains('"inputLength" : 5'),
            'the length is recorded, the input itself is not'
        );
        System.assert(
            !written.Message__c.contains('12345'),
            'rejected input must not be echoed into the log'
        );
    }
}