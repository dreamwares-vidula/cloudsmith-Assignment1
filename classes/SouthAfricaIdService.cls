/**
 * @Class Name  : SouthAfricaIdService
 * @Author      : Dreamwares
 * @CreateDate  : 19-08-2026
 * @Purpose     : Persistence and processing for ID searches.One South_Africa_ID_Record__c record is maintained per SA ID hash, with
 * Search_Count__c incremented for each repeated search.
 */
public without sharing class SouthAfricaIdService {
  
    /**
     * @Class Name  : PersistResult    
     * @Purpose     : To return the search Count with recordId based on the SA ID number
     **/
    public class PersistResult {
        public Id recordId;
        public Integer searchCount;
    }
   
    /**
     * @Method Name : hashId    
     * @Purpose     : Derives the stable, non-reversible storage key for an ID number.
     * @Param       : normalizedId The validated 13-digit SA ID number.
     * @return      : 64-character lowercase HMAC-SHA256 hash.
     **/
    public static String hashId(String normalizedId) {
        Integration_Secret__c secret =
            Integration_Secret__c.getOrgDefaults();

        String pepper =
            secret != null
                ? secret.Id_Hash_Pepper__c
                : null;

        if (String.isBlank(pepper)) {
            pepper = UserInfo.getOrganizationId();
        }

        Blob mac = Crypto.generateMac(
            'hmacSHA256',
            Blob.valueOf(normalizedId),
            Blob.valueOf(pepper)
        );

        return EncodingUtil.convertToHex(mac);
    }

    /**
     * @Method Name : recordSearch  
     * @Purpose     : To save the search record and api status for future reference.
     * @param decoded Validated and decoded SA ID information.
     * @param saIdNumber Raw SA ID number entered by the user.
     * @param holidayStatus Holiday retrieval status.
     * @param apiStatus API status.
     * @param apiError API error message, if applicable.
     * @param correlationId Request correlation Id.
     * @return PersistResult; see the class for what is and is not guaranteed.
     * @throws SouthAfricaIdException DML when the insert fails,
     *         EVENT when the publish is rejected
     */    
    public static PersistResult recordSearch(
        SouthAfricaIdDecodeResult decoded,
        String saIdNumber,
        String holidayStatus,
        String apiStatus,
        String apiError,
        String correlationId
    ) {
        String hashVal = hashId(decoded.normalizedId);
        South_Africa_ID_Record__c existing = getRecordByHash(hashVal);       
        SA_ID_Search__e evt = buildEvent(
            hashVal,
            decoded,
            holidayStatus,
            apiStatus,
            apiError,
            correlationId
        );

        PersistResult result = new PersistResult();
        if (existing == null) {
            result.recordId = insertFirstSearch(hashVal, saIdNumber, evt);
            result.searchCount = 1;
            return result;
        }

        Database.SaveResult publishResult = EventBus.publish(evt);
        if (!publishResult.isSuccess()) {
            SouthAfricaIdException eventEx = new SouthAfricaIdException(
                'EVENT',
                'We could not save your search. Please try again.'
            );            
            ExceptionLogger.log(
                ExceptionLogger.entry(ExceptionLogger.CATEGORY_PLATFORM_EVENT)
                    .source('SouthAfricaIdService', 'recordSearch')
                    .thrown(eventEx)
                    .message(
                        'EventBus.publish rejected SA_ID_Search__e: ' +
                        describeErrors(publishResult.getErrors())
                    )
                    .context('existingRecordId', existing.Id)
            );
            throw eventEx;
        }

        result.recordId = existing.Id;
        result.searchCount = currentCount(existing) + 1;
        return result;
    }

    /**
     * @Method Name : insertFirstSearch    
     * @Purpose     : Creates the record for an ID being searched for the first time.
     * Two visitors can reach this simultaneously for the same hash and both
     * insert, because SA_ID_Hash__c is not enforced unique and nothing here
     * locks. The duplicate is tolerated rather than prevented: getRecordsByHash
     * resolves a hash to the oldest row, so every later search still lands on
     * one record and only the stray row is left behind.     *
     * @param       : hashVal    SA ID hash.
     * @param       : saIdNumber Raw SA ID number; written once, at creation only.
     * @param       : evt Carrier for the decoded and audit values.
     * @return      : the new record Id
     * @throws SouthAfricaIdException DML when the insert fails
     */
    private static Id insertFirstSearch(
        String hashVal,
        String saIdNumber,
        SA_ID_Search__e evt
    ) {
        South_Africa_ID_Record__c rec = new South_Africa_ID_Record__c(
            SA_ID_Hash__c = hashVal,
            Search_Count__c = 1,
            South_Africa_ID_Number__c = saIdNumber
        );

        applyEvent(rec, evt);

        try {
            return SouthAfricaDataService.saveRecord(rec);
        } catch (DmlException dmlEx) {            
            SouthAfricaIdException wrapped = new SouthAfricaIdException(
                'DML',
                'We could not save your search. Please try again.'
            );           
            ExceptionLogger.log(
                ExceptionLogger.entry(ExceptionLogger.CATEGORY_DML)
                    .source('SouthAfricaIdService', 'insertFirstSearch')
                    .code('DML')
                    .thrown(dmlEx)
                    .userMessage(wrapped.userMessage)
                    .idHash(hashVal)
                    .context('operation', 'insert South_Africa_ID_Record__c')
                    .context('dmlFieldNames', dmlEx.getNumDml() > 0
                        ? String.valueOf(dmlEx.getDmlFieldNames(0))
                        : null)
                    .context('dmlStatusCode', dmlEx.getNumDml() > 0
                        ? String.valueOf(dmlEx.getDmlType(0))
                        : null)
            );

            throw wrapped;
        }
    }

     /**
     * @Method Name : describeErrors   
     * @Purpose     : Flattens Database.Error entries into one readable line for the log.    
     * @param       : List of Database.Error
     */
    /** Flattens Database.Error entries into one readable line for the log. */
    private static String describeErrors(List<Database.Error> errors) {
        if (errors == null || errors.isEmpty()) {
            return 'no error detail supplied';
        }
        List<String> parts = new List<String>();
        for (Database.Error err : errors) {
            parts.add(err.getStatusCode() + ': ' + err.getMessage());
        }
        return String.join(parts, ' | ');
    }

    /**
     * @Method Name : applySearchEvents  
     * @Purpose     : Writes the searches carried by a batch of events.
     * Runs as the Automated Process user via SA_IDSearchEventTrigger, which is
     * what makes the UPDATE legal at all.
     * @param       : events the delivered batch; safe to pass an empty list
     */
    public static void applySearchEvents(List<SA_ID_Search__e> events) {
        if (events == null || events.isEmpty()) {
            return;
        }
        ExceptionLogger.startRequest(correlationIdOf(events));
      
        Map<String, Integer> incrementsByHash = new Map<String, Integer>();
        Map<String, SA_ID_Search__e> latestByHash =
            new Map<String, SA_ID_Search__e>();

        for (SA_ID_Search__e evt : events) {
            if (String.isBlank(evt.SA_ID_Hash__c)) {
                continue;
            }

            Integer seenSoFar =
                incrementsByHash.containsKey(evt.SA_ID_Hash__c)
                    ? incrementsByHash.get(evt.SA_ID_Hash__c)
                    : 0;

            incrementsByHash.put(evt.SA_ID_Hash__c, seenSoFar + 1);
            latestByHash.put(evt.SA_ID_Hash__c, evt);
        }

        if (latestByHash.isEmpty()) {
            return;
        }

        Map<String, South_Africa_ID_Record__c> existingByHash;

        try {
            existingByHash = getRecordsByHash(latestByHash.keySet());
        } catch (Exception queryEx) {          
            ExceptionLogger.log(
                ExceptionLogger.entry(ExceptionLogger.CATEGORY_QUERY)
                    .source('SouthAfricaIdService', 'applySearchEvents')
                    .thrown(queryEx)
                    .context('hashCount', latestByHash.size())
                    .context('eventCount', events.size())
            );

            ExceptionLogger.flush();
            return;
        }

        List<South_Africa_ID_Record__c> toSave =
            new List<South_Africa_ID_Record__c>();

        for (String hashVal : latestByHash.keySet()) {
            SA_ID_Search__e evt = latestByHash.get(hashVal);

            South_Africa_ID_Record__c rec = existingByHash.get(hashVal);

            if (rec == null) {               
                rec = new South_Africa_ID_Record__c(
                    SA_ID_Hash__c = hashVal,
                    Search_Count__c = 0
                );
            }

            try {
                rec.Search_Count__c =
                    currentCount(rec) + incrementsByHash.get(hashVal);

                applyEvent(rec, evt);

                toSave.add(rec);
            } catch (Exception mapEx) {              
                ExceptionLogger.log(
                    ExceptionLogger.entry(ExceptionLogger.CATEGORY_TRANSFORMATION)
                        .source('SouthAfricaIdService', 'applySearchEvents')
                        .thrown(mapEx)
                        .idHash(hashVal)
                        .context('replayId', evt.ReplayId)
                        .context('correlationId', evt.Request_Correlation_Id__c)
                        .context('increment', incrementsByHash.get(hashVal))
                );
            }
        }

        try {
            SouthAfricaDataService.saveRecords(toSave);
        } catch (Exception dmlEx) {          
            ExceptionLogger.log(
                ExceptionLogger.entry(ExceptionLogger.CATEGORY_DML)
                    .source('SouthAfricaIdService', 'applySearchEvents')
                    .thrown(dmlEx)
                    .message(
                        'Audit write for ' + toSave.size() + ' record(s) was lost; ' +
                        'the searches they represent are not recorded. ' +
                        summariseDml(dmlEx)
                    )
                    .context('recordCount', toSave.size())
                    .context('eventCount', events.size())
                    .context('hashes', new List<String>(latestByHash.keySet()))
            );
        } finally {            
            ExceptionLogger.flush();
        }
    }

   /**
     * @Method Name : correlationIdOf
     * @Purpose     : Correlation id to log this delivery under: the first one carried by the
     * batch, or null if none of the events had one.
     * @return      : Return requested Correlation Id
     */
    private static String correlationIdOf(List<SA_ID_Search__e> events) {
        for (SA_ID_Search__e evt : events) {
            if (String.isNotBlank(evt.Request_Correlation_Id__c)) {
                return evt.Request_Correlation_Id__c;
            }
        }
        return null;
    }

   /**
     * @Method Name : summariseDml
     * @Purpose     : Adds the row-level detail that a DmlException carries beyond its text.
     * @return      : Returns DML Exception
     */
    private static String summariseDml(Exception ex) {
        if (!(ex instanceof DmlException)) {
            return '';
        }

        DmlException dmlEx = (DmlException) ex;
        List<String> parts = new List<String>();

        for (Integer i = 0; i < dmlEx.getNumDml(); i++) {
            parts.add(
                'row ' + dmlEx.getDmlIndex(i) +
                ' ' + dmlEx.getDmlType(i) +
                ' on ' + dmlEx.getDmlFieldNames(i)
            );
        }

        return parts.isEmpty() ? '' : String.join(parts, '; ');
    }

   /**
     * @Method Name	: buildEvent
     * @Purpose		: Build SA ID Search event record 
     * @Param		: StholidayStatus
     * @Param		: String hashVal,
     * @Param		: SouthAfricaIdDecodeResult decoded,
     * @Param		: String holidayStatus,
     * @Param		: String apiStatus,
     * @Param		: String apiError,
     * @Param		: String correlationId 
     */
    private static SA_ID_Search__e buildEvent(
        String hashVal,
        SouthAfricaIdDecodeResult decoded,
        String holidayStatus,
        String apiStatus,
        String apiError,
        String correlationId
    ) {
        return new SA_ID_Search__e(
            SA_ID_Hash__c = hashVal,
            Date_of_Birth__c = decoded.dateOfBirth,
            Birth_Year__c = decoded.birthYear,
            Birth_Month__c = decoded.birthMonth,
            Birth_Day__c = decoded.birthDay,
            Gender__c = decoded.gender,
            Citizenship_Status__c = decoded.citizenshipStatus,
            Holiday_Retrieval_Status__c = holidayStatus,
            Last_API_Status__c = apiStatus,
            API_Error_Message__c =
                apiError == null
                    ? null
                    : apiError.left(255),
            Request_Correlation_Id__c = correlationId,
            Searched_At__c = System.now()
        );
    }

    /**
     * @Method Name	: applyEvent
     * @Purpose		: Copies the decoded attributes and search/API audit values from an event onto the record.
     * @Param		: South_Africa_ID_Record__c
     * @Param		: Event SA_ID_Search__e
     */
    private static void applyEvent(
        South_Africa_ID_Record__c rec,
        SA_ID_Search__e evt
    ) {
        rec.Date_of_Birth__c =
            evt.Date_of_Birth__c;

        rec.Birth_Year__c =
            evt.Birth_Year__c;

        rec.Birth_Month__c =
            evt.Birth_Month__c;

        rec.Birth_Day__c =
            evt.Birth_Day__c;

        rec.Gender__c =
            evt.Gender__c;

        rec.Citizenship_Status__c =
            evt.Citizenship_Status__c;
       
        DateTime searchedAt =
            evt.Searched_At__c == null
                ? evt.CreatedDate
                : evt.Searched_At__c;

        rec.Last_Searched__c =
            searchedAt;

        rec.Validation_Status__c =
            'Valid';

        rec.Holiday_Retrieval_Status__c =
            evt.Holiday_Retrieval_Status__c;

        rec.Last_API_status__c =
            evt.Last_API_Status__c;

        rec.API_Error_Message__c =
            evt.API_Error_Message__c;
        
        if (evt.Holiday_Retrieval_Status__c != 'Failed') {
            rec.Holiday_Last_Retrieved__c =
                searchedAt;
        }

        rec.Request_Correlation_Id__c =
            evt.Request_Correlation_Id__c;
    }

    /**
     * @Method Name	: getRecordByHash
     * @Purpose		: Retrieves an existing record using the SA ID hash.
     * @Param		: hashVal SA ID hash.
     * @return		: Existing record or null when no record exists.
     */
    private static South_Africa_ID_Record__c getRecordByHash(
        String hashVal
    ) {
        Map<String, South_Africa_ID_Record__c> found =
            getRecordsByHash(new Set<String>{ hashVal });

        return found.get(hashVal);
    }

   /**
     * @Method Name	: getRecordsByHash
     * @Purpose		: Create map of hash with Records
     * @Param		: hashes SA ID hashes to look up.
     * @return		: map of hash to record; missing hashes are simply absent.
     */
    private static Map<String, South_Africa_ID_Record__c> getRecordsByHash(
        Set<String> hashes
    ) {
        Map<String, South_Africa_ID_Record__c> byHash =
            new Map<String, South_Africa_ID_Record__c>();

        for (South_Africa_ID_Record__c rec : [
            SELECT
                Id,
                Search_Count__c,
                Holiday_Last_Retrieved__c,
                SA_ID_Hash__c
            FROM South_Africa_ID_Record__c
            WHERE SA_ID_Hash__c IN :hashes
            ORDER BY CreatedDate ASC
        ]) {
            if (!byHash.containsKey(rec.SA_ID_Hash__c)) {
                byHash.put(rec.SA_ID_Hash__c, rec);
            }
        }

        return byHash;
    }

    /**
     * @Method Name	: currentCount     
     * @Purpose		: Search_Count__c as an Integer, treating a null or missing record as 0.
     * @Param		: South_Africa_ID_Record__c record
     * @return		: Return search count
     */
    private static Integer currentCount(South_Africa_ID_Record__c rec) {
        return rec == null || rec.Search_Count__c == null
            ? 0
            : Integer.valueOf(rec.Search_Count__c);
    }
}