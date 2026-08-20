/**
 * @Class Name  : SouthAfricaDataService
 * @Author      : Dreamwares
 * @CreateDate  : 19-08-2026
 * @Purpose     : This is utility class use to handles the DML operation
 */
public without sharing class SouthAfricaDataService {

    /**
     * @Method Name : insertRecord    
     * @Purpose     : Inserts a new South Africa ID record.
     * @param		: recordToInsert Record to insert
     * @return		: The inserted record Id
     */
    public static Id insertRecord(
        South_Africa_ID_Record__c recordToInsert
    ) {
        insert recordToInsert;
        return recordToInsert.Id;
    }

    /**
     * @Method Name : updateRecord    
     * @Purpose     : Updates an existing South Africa ID record.
     * @param		: recordToUpdate Record to update
     * @return		: The updated record Id
     */
    public static Id updateRecord(
        South_Africa_ID_Record__c recordToUpdate
    ) {
        update recordToUpdate;
        return recordToUpdate.Id;
    }

    /**
     * @Method Name : saveRecord    
     * @Purpose     : Inserts or updates a record depending on whether an Id exists.   
     * Keeping this decision here avoids repeated DML logic in callers.
     * @param		: recordToSave Record to persist
     * @return		: The persisted record Id
     */
    public static Id saveRecord(
        South_Africa_ID_Record__c recordToSave
    ) {
        if (recordToSave == null) {
            throw new SouthAfricaIdException(
                'DML',
                'Record cannot be null.'
            );
        }

        saveRecords(new List<South_Africa_ID_Record__c>{ recordToSave });

        return recordToSave.Id;
    }

    /**
     * @Method Name : saveRecords    
     * @Purpose     : To handle bulk record insert and upate the South_Africa_ID_Record__c
     * @param		: List of South_Africa_ID_Record__crecords to Save and to persist; null or empty is a no-op
     */
    public static void saveRecords(
        List<South_Africa_ID_Record__c> recordsToSave
    ) {
        if (recordsToSave == null || recordsToSave.isEmpty()) {
            return;
        }

        List<South_Africa_ID_Record__c> toInsert =
            new List<South_Africa_ID_Record__c>();

        List<South_Africa_ID_Record__c> toUpdate =
            new List<South_Africa_ID_Record__c>();

        for (South_Africa_ID_Record__c rec : recordsToSave) {
            if (rec == null) {
                continue;
            }

            if (rec.Id == null) {
                toInsert.add(rec);
            } else {
                toUpdate.add(rec);
            }
        }

        if (!toInsert.isEmpty()) {
            insert toInsert;
        }

        if (!toUpdate.isEmpty()) {
            update toUpdate;
        }
    }
}