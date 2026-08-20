/**
 * @Class Name	: SouthAfricaIdSearchResult
 * @Author		: Dreamwares
 * @CreateDate	: 19-08-2026
 * @Purpose		: Wrapper class send the extracted details based on the 
 * 				  South Africa Id Number with respective list of current year holidays to the 'saIdHolidaySearch' lwc componenet.
 **/
public with sharing class SouthAfricaIdSearchResult {
    @AuraEnabled public Boolean success;    
    @AuraEnabled public Boolean holidaysAvailable;   
    @AuraEnabled public String correlationId;    
    @AuraEnabled public Date dateOfBirth;
    @AuraEnabled public Integer birthYear;
    @AuraEnabled public String gender;
    @AuraEnabled public String citizenshipStatus;
    @AuraEnabled public String userMessage;    
    @AuraEnabled public String holidayMessage;
    @AuraEnabled public Integer currentYear;
    @AuraEnabled public List<HolidayDto> holidays;
    public Integer searchCount; 

}