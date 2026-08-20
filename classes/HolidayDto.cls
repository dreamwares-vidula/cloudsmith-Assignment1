/** 
 * @Class Name	: HolidayDto
 * @Author		: Dreamwares
 * @CreateDate	: 19-08-2026
 * @Purpose		: Wrapper class for a single public holiday returned to the LWC.
 * 				  Holiday list returned by the Calendarific API.
 **/
public with sharing class HolidayDto {
   
    @AuraEnabled public String name;
    @AuraEnabled public String holidayDate;
    @AuraEnabled public String description;
    @AuraEnabled public String holidayType;
    @AuraEnabled public String primaryType;
    @AuraEnabled public String location;
    @AuraEnabled public String country;
    @AuraEnabled public String currentYear;
}