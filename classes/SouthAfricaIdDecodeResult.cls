/**
 * @Class Name	: SouthAfricaIdDecodeResult
 * @Author		: Dreamwares
 * @CreateDate	: 19-08-2026
 * @Purpose		: Used as DTO of map the values after extracting the South Africa Id Number
 **/
public with sharing class SouthAfricaIdDecodeResult {    
    @AuraEnabled public Boolean isValid;
    @AuraEnabled public Date dateOfBirth;
    @AuraEnabled public Integer birthYear;
    @AuraEnabled public Integer birthMonth;
    @AuraEnabled public Integer birthDay;
    @AuraEnabled public String gender;
    @AuraEnabled public String citizenshipStatus;
    @AuraEnabled public String errorCode;
    @AuraEnabled public String errorMessage;
    public String normalizedId;
}