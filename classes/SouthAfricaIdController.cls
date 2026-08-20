/**
 * @Class Name	: SouthAfricaIdController
 * @Author		: Dreamwares
 * @CreateDate	: 19-08-2026
 * @Purpose		: Wrapper class for a single public holiday returned to the LWC.
 * 				  Holiday list returned by the Calendarific API.
 **/
 
public with sharing class SouthAfricaIdController {  
    /**
     * @Method Name	: searchById
     * @CreateDate	: 19-08-2026
     * @Purpose		: To Validate SAId number, calling the Calendarific api, create the SAId number record if found
     * 				  Return wrapper class to saIdHolidaySearch lwc to show the processed result on the UI.
     * @Param		: South Africa Id Number (saIdNumber)
     **/
    @AuraEnabled
    public static SouthAfricaIdSearchResult searchById(String saIdNumber) {
        SouthAfricaIdSearchResult payload = new SouthAfricaIdSearchResult();        
        payload.correlationId = UUID.randomUUID().toString();
        payload.holidays = new List<HolidayDto>();
        ExceptionLogger.startRequest(payload.correlationId);

        try {
            SouthAfricaIdDecodeResult decoded = SouthAfricaIdDecoder.validateAndDecode(saIdNumber);            
            if (!decoded.isValid) {
                payload.success = false;
                payload.userMessage = decoded.errorMessage;
                logRejectedInput(decoded, saIdNumber);
                return payload;
            }

            // From here on the hash is known, so every later entry can say
            // which ID the failure belonged to without holding the number.
            ExceptionLogger.setIdHash(SouthAfricaIdService.hashId(decoded.normalizedId));

            // Callout first - after the publish below, Apex would block it.
            CalendarificService.HolidayResponse holidays =
                CalendarificService.getHolidays(decoded.birthYear);
           
            String holidayStatus;
            String apiStatus;
            String apiError;
            if (holidays.success == true) {
                holidayStatus = holidays.holidays.isEmpty() ? 'Empty' : 'Retrieved';
                apiStatus = 'Success';
            } else {
                holidayStatus = 'Failed';
                apiStatus = 'Error';             
                apiError = holidays.statusCode;
            }
            
            SouthAfricaIdService.PersistResult saved = SouthAfricaIdService.recordSearch(
                decoded,
                saIdNumber,
                holidayStatus,
                apiStatus,
                apiError,
                payload.correlationId
            );
            
            payload.success = true;
            payload.dateOfBirth = decoded.dateOfBirth;
            payload.birthYear = decoded.birthYear;
            payload.gender = decoded.gender;
            payload.citizenshipStatus = decoded.citizenshipStatus;            
            payload.searchCount = saved.searchCount;
            payload.holidaysAvailable = holidays.success == true;
            payload.holidays = holidays.holidays;
            payload.holidayMessage = holidays.userMessage;          
            payload.currentYear = System.now().year();
            return payload;
        } catch (SouthAfricaIdException appEx) {          
            payload.success = false;
            payload.userMessage = appEx.userMessage;            
            ExceptionLogger.log(
                ExceptionLogger.entry(categoryFor(appEx))
                    .source('SouthAfricaIdController', 'searchById')
                    .thrown(appEx)
            );
            return payload;
        } catch (Exception ex) {            
            payload.success = false;
            payload.userMessage = 'Something went wrong while processing your request. Please try again.';
            ExceptionLogger.log(
                ExceptionLogger.entry(ExceptionLogger.CATEGORY_UNEXPECTED)
                    .severity(ExceptionLogger.SEVERITY_CRITICAL)
                    .source('SouthAfricaIdController', 'searchById')
                    .thrown(ex)
                    .userMessage(payload.userMessage)
            );
            return payload;
        } finally {            
            ExceptionLogger.flush();
        }
    }

    
    /**
     * @Method Name	: logRejectedInput
     * @CreateDate	: 19-08-2026
     * @Purpose		: To track the exception ocurred in various operations.
     * @Param		: SouthAfricaIdDecodeResult dto and South Africa Id Number (saIdNumber)
     **/
    private static void logRejectedInput(
        SouthAfricaIdDecodeResult decoded,
        String saIdNumber
    ) {
        ExceptionLogger.log(
            ExceptionLogger.entry(ExceptionLogger.CATEGORY_VALIDATION)
                .severity(ExceptionLogger.SEVERITY_WARNING)
                .source('SouthAfricaIdDecoder', 'validateAndDecode')
                .code(decoded.errorCode)
                .message('ID number rejected by rule ' + decoded.errorCode + '.')
                .userMessage(decoded.errorMessage)
                .context(
                    'inputLength',
                    saIdNumber == null ? 0 : saIdNumber.trim().length()
                )
        );
    }

   /**
     * @Method Name	: categoryFor
     * @CreateDate	: 19-08-2026
     * @Purpose		: To Match the exception code and return the exception type.
     * @Param		: SouthAfricaIdException instance
     **/
    private static String categoryFor(SouthAfricaIdException appEx) {
        if (appEx.errorCode == 'CONFIG') {
            return ExceptionLogger.CATEGORY_CONFIGURATION;
        }
        if (appEx.errorCode == 'DML') {
            return ExceptionLogger.CATEGORY_DML;
        }
        if (appEx.errorCode == 'EVENT') {
            return ExceptionLogger.CATEGORY_PLATFORM_EVENT;
        }
        if (appEx.errorCode == 'JSON') {
            return ExceptionLogger.CATEGORY_PARSING;
        }
        return ExceptionLogger.CATEGORY_UNEXPECTED;
    }
}