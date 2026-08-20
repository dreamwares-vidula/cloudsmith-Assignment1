/**
 * @Class Name	: CalendarificService
 * @Author		: Dreamwares
 * @CreateDate	: 19-08-2026
 * @Purpose		: Apex class to handle API callout to Calendarific API to fetch South African public holidays.  
 * @description	: This class is responsible for making HTTP callouts to the Calendarific API, parsing the response, and returning a list of public holidays. 
 *                  It also handles error logging and user-friendly messages for various failure scenarios.
 * 				  Holiday list returned by the Calendarific API.
 **/
public with sharing class CalendarificService {
   /**
     * Holds Calendarific integration configuration.
     */
    private class IntegrationConfig {
        String apiUrl;
        String apiKey;
    }
    /**
     * @Method Name	: apiKey
     * @CreateDate	: 19-08-2026
     * @Purpose		: To read the Calendarific API key from the Integration_Secret__c custom setting.
     * 			  Logs a configuration exception and throws when the org default is missing or the key is blank.
     * @Param		: None
     **/
    private static String apiKey() {
        Integration_Secret__c secret = Integration_Secret__c.getOrgDefaults();
        if (secret == null || String.isBlank(secret.Calendarific_API_Key__c)) {            
            SouthAfricaIdException configEx = new SouthAfricaIdException(
                'CONFIG',
                'We could not retrieve the public holiday information at this time. Please try again later.'
            );
            ExceptionLogger.log(
                ExceptionLogger.entry(ExceptionLogger.CATEGORY_CONFIGURATION)
                    .severity(ExceptionLogger.SEVERITY_CRITICAL)
                    .source('CalendarificService', 'apiKey')
                    .thrown(configEx)
                    .message(
                        'Integration_Secret__c org default is missing or has a blank ' +
                        'Calendarific_API_Key__c.'
                    )
                    .context('orgDefaultFound', secret != null)
            );

            throw configEx;
        }
        return secret.Calendarific_API_Key__c.trim();
    }
    /**
     * @Method Name	: getIntegrationConfig
     * @CreateDate	: 19-08-2026
     * @Purpose		: To read the Calendarific API URL and API key from the Integration_Secret__c custom setting.
     * 			  Returns them as an IntegrationConfig instance, throwing when either value is not configured.
     * @Param		: None
     **/
    private static IntegrationConfig getIntegrationConfig() {
        Integration_Secret__c secret = Integration_Secret__c.getOrgDefaults();
        
        if (
            secret == null ||
            String.isBlank(secret.Calendarific_API_Key__c) ||
            String.isBlank(secret.Calendarific_API_Url__c)
        ) {
            SouthAfricaIdException configEx = new SouthAfricaIdException(
                'CONFIG',
                'We could not retrieve the public holiday information at this time. Please try again later.'
            );
            
            ExceptionLogger.log(
                ExceptionLogger.entry(ExceptionLogger.CATEGORY_CONFIGURATION)
                .severity(ExceptionLogger.SEVERITY_CRITICAL)
                .source('CalendarificService', 'getIntegrationConfig')
                .thrown(configEx)
                .message(
                    'Integration_Secret__c org default is missing or has a blank ' +
                    'Calendarific_API_Url__c or Calendarific_API_Key__c.'
                )
                .context('orgDefaultFound', secret != null)
                .context(
                    'apiUrlConfigured',
                    secret != null && !String.isBlank(secret.Calendarific_API_Url__c)
                )
                .context(
                    'apiKeyConfigured',
                    secret != null && !String.isBlank(secret.Calendarific_API_Key__c)
                )
            );
            
            throw configEx;
        }
        
        IntegrationConfig config = new IntegrationConfig();
        config.apiUrl = secret.Calendarific_API_Url__c.trim();
        config.apiKey = secret.Calendarific_API_Key__c.trim();
        
        return config;
    }
    
    /**
     * Holds the outcome of a holiday callout returned to the caller.
     */
    public class HolidayResponse {
       
        public Boolean success;
        public String statusCode;
        public String userMessage;
        public List<HolidayDto> holidays = new List<HolidayDto>();
    }


    /**
     * @Method Name	: getHolidays
     * @CreateDate	: 19-08-2026
     * @Purpose		: To call the Calendarific API and fetch the South African national public holidays for the current year.
     * 			  Returns a HolidayResponse carrying the success flag, status code, user message and holiday list,
     * 			  logging any validation, callout, HTTP or parsing failure along the way.
     * @Param		: Birth year decoded from the South Africa Id Number (year)
     **/
    public static HolidayResponse getHolidays(Integer year) {
        HolidayResponse result = new HolidayResponse();
        String currentYear = String.valueOf(System.now().year());

        
        if (year > 2049) {
            result.success = false;
            result.userMessage = 'Holiday information is not available for this birth year.';
            result.statusCode = 'YEAR_UNSUPPORTED';

         
            ExceptionLogger.log(
                ExceptionLogger.entry(ExceptionLogger.CATEGORY_VALIDATION)
                    .severity(ExceptionLogger.SEVERITY_WARNING)
                    .source('CalendarificService', 'getHolidays')
                    .code(result.statusCode)
                    .message('Birth year is outside the range the provider supports.')
                    .userMessage(result.userMessage)
                    .context('birthYear', year)
            );

            return result;
        }
        
		/*
         * Read API URL and API key from Custom Setting.
         */        IntegrationConfig config =
            getIntegrationConfig();
      
        HttpRequest req = new HttpRequest();
        req.setMethod('GET');
        req.setTimeout(10000);
        req.setHeader('Accept', 'application/json');
        req.setEndpoint(
            config.apiUrl +
            '?api_key=' + EncodingUtil.urlEncode(config.apiKey, 'UTF-8') +
            '&country=ZA' +
            '&year=' + currentYear +
            '&type=national'
        );

       
        HttpResponse res;
        try {
            res = new Http().send(req);
        } catch (System.CalloutException ex) {
            result.success = false;
            result.statusCode = 'CALLOUT';
            result.userMessage =
                'We were able to validate your ID Number, but we could not retrieve the public holiday information at this time. Please try again later.';

            ExceptionLogger.log(
                ExceptionLogger.entry(ExceptionLogger.CATEGORY_CALLOUT)
                    .source('CalendarificService', 'getHolidays')
                    .code(result.statusCode)
                    .thrown(ex)
                    .userMessage(result.userMessage)
                    // endpoint() drops the query string, so the API key in it
                    // is never written to the log.
                    .endpoint(req.getEndpoint())
                    .context('timeoutMs', 10000)
                    .context('holidayYear', currentYear)
            );

            return result;
        }

        Integer httpCode = res.getStatusCode();
        if (httpCode != 200) {
            result.success = false;
            result.statusCode = String.valueOf(httpCode);
            result.userMessage = userMessageForHttp(httpCode);

            // 429 is throttling and 5xx is the provider's own problem - both
            // pass, and are expected to clear on their own. A 401/403 will not
            // clear without an admin, so it is raised to Critical.
            ExceptionLogger.log(
                ExceptionLogger.entry(ExceptionLogger.CATEGORY_CALLOUT)
                    .severity(
                        httpCode == 401 || httpCode == 403
                            ? ExceptionLogger.SEVERITY_CRITICAL
                            : ExceptionLogger.SEVERITY_ERROR
                    )
                    .source('CalendarificService', 'getHolidays')
                    .code('HTTP_' + httpCode)
                    .message('Calendarific returned ' + res.getStatus())
                    .userMessage(result.userMessage)
                    .endpoint(req.getEndpoint())
                    .httpStatus(httpCode)
                    .context('holidayYear', currentYear)
                    // Enough of the body to recognise the provider's own error
                    // envelope, without storing a page of HTML.
                    .context('responseBodyPreview', preview(res.getBody()))
            );

            return result;
        }

       
        try {
            result.holidays = filterNationalHolidays(parseHolidays(res.getBody()));
        } catch (Exception parseEx) {
            result.success = false;
            result.statusCode = 'JSON';
            result.userMessage =
                'We were able to validate your ID Number, but holiday information was in an unexpected format. Please try again later.';

          
            ExceptionLogger.log(
                ExceptionLogger.entry(ExceptionLogger.CATEGORY_PARSING)
                    .source('CalendarificService', 'getHolidays')
                    .code(result.statusCode)
                    .thrown(parseEx)
                    .userMessage(result.userMessage)
                    .endpoint(req.getEndpoint())
                    .httpStatus(httpCode)
                    .context('holidayYear', currentYear)
                    .context('responseBodyPreview', preview(res.getBody()))
            );

            return result;
        }

        result.success = true;
        result.statusCode = '200';
        // Success with nothing to show still needs an explanation in the UI.
        if (result.holidays.isEmpty()) {
            result.userMessage = 'No public holidays were found for your birth year.';
        }
        return result;
    }

    
    /**
     * @Method Name	: parseHolidays
     * @CreateDate	: 19-08-2026
     * @Purpose		: To parse the Calendarific JSON response body into a list of HolidayDto records.
     * 			  Throws a SouthAfricaIdException when the payload is not a Calendarific response.
     * @Param		: Raw JSON response body returned by the Calendarific API (body)
     **/
    @TestVisible
    static List<HolidayDto> parseHolidays(String body) {
        List<HolidayDto> output = new List<HolidayDto>();
        Map<String, Object> root = (Map<String, Object>) JSON.deserializeUntyped(body);
        // No `response` node means this is not a Calendarific payload at all -
        // an error envelope or an HTML error page. Worth distinguishing from
        // a well-formed payload that simply lists nothing.
        if (root == null || !root.containsKey('response')) {
            throw new SouthAfricaIdException('JSON', 'Unexpected response');
        }
        Object responseObj = root.get('response');
        if (!(responseObj instanceof Map<String, Object>)) {
            return output;
        }
        Map<String, Object> response = (Map<String, Object>) responseObj;
        Object holidaysObj = response.get('holidays');
        if (!(holidaysObj instanceof List<Object>)) {
            return output;
        }
        for (Object item : (List<Object>) holidaysObj) {
            Map<String, Object> h = (Map<String, Object>) item;
            HolidayDto dto = new HolidayDto();
            dto.name = (String) h.get('name');
            dto.description = (String) h.get('description');
            // `locations` is a free-text field, occasionally not a plain string.
            dto.location = h.get('locations') == null ? null : String.valueOf(h.get('locations'));
            // date.iso is normally 'yyyy-MM-dd' but can carry a time or offset
            // for observance entries; trim to the date so the LWC can compare
            // birthdays with a plain MM-DD string match.
            Map<String, Object> dateNode = (Map<String, Object>) h.get('date');
            if (dateNode != null) {
                dto.holidayDate = String.valueOf(dateNode.get('iso'));
                if (dto.holidayDate != null && dto.holidayDate.length() >= 10) {
                    dto.holidayDate = dto.holidayDate.substring(0, 10);
                }
            }
            // `type` is an array; flatten it so isNationalHoliday() and the UI
            // both work off one string.
            Object typeObj = h.get('type');
            if (typeObj instanceof List<Object>) {
                List<String> types = new List<String>();
                for (Object t : (List<Object>) typeObj) {
                    types.add(String.valueOf(t));
                }
                dto.holidayType = String.join(types, ', ');
            }
            dto.primaryType = h.get('primary_type') == null
                ? dto.holidayType
                : String.valueOf(h.get('primary_type'));
            Object countryObj = h.get('country');
            if (countryObj instanceof Map<String, Object>) {
                dto.country = String.valueOf(((Map<String, Object>) countryObj).get('name'));
            } else {
                // Safe default: this service only ever queries country=ZA.
                dto.country = 'South Africa';
            }
            output.add(dto);
        }
        return output;
    }

    
    /**
     * @Method Name	: filterNationalHolidays
     * @CreateDate	: 19-08-2026
     * @Purpose		: To keep only the national public holidays from the parsed holiday list.
     * @Param		: Parsed holiday list returned by parseHolidays (holidays)
     **/
    @TestVisible
    static List<HolidayDto> filterNationalHolidays(List<HolidayDto> holidays) {
        List<HolidayDto> national = new List<HolidayDto>();
        if (holidays == null) {
            return national;
        }
        for (HolidayDto dto : holidays) {
            if (isNationalHoliday(dto)) {
                national.add(dto);
            }
        }
        return national;
    }

   
    /**
     * @Method Name	: isNationalHoliday
     * @CreateDate	: 19-08-2026
     * @Purpose		: To check whether a holiday is a national or public holiday, based on its type and primary type.
     * @Param		: Holiday record to be checked (dto)
     **/
    private static Boolean isNationalHoliday(HolidayDto dto) {
        if (dto == null) {
            return false;
        }
        String types = dto.holidayType == null ? '' : dto.holidayType.toLowerCase();
        String primary = dto.primaryType == null ? '' : dto.primaryType.toLowerCase();
        return types.contains('national holiday')
            || primary.contains('national holiday')
            || primary.contains('public holiday');
    }

    
    /**
     * @Method Name	: preview
     * @CreateDate	: 19-08-2026
     * @Purpose		: To trim the response body to the first 1000 characters so that a large payload is not written to the log.
     * @Param		: Response body received from the Calendarific API (body)
     **/
    private static String preview(String body) {
        if (String.isBlank(body)) {
            return body;
        }
        return body.length() <= 1000
            ? body
            : body.left(1000) + '... [truncated, ' + body.length() + ' chars]';
    }  
   
    /**
     * @Method Name	: userMessageForHttp
     * @CreateDate	: 19-08-2026
     * @Purpose		: To match the HTTP status code returned by the Calendarific API and return the matching user friendly message.
     * @Param		: HTTP status code returned by the Calendarific API (code)
     **/
    private static String userMessageForHttp(Integer code) {
        if (code == 401 || code == 403) {
            return 'We were able to validate your ID Number, but we could not retrieve the public holiday information at this time. Please try again later.';
        }
        if (code == 429) {
            return 'Holiday information is temporarily busy. Please try again later.';
        }
        if (code == 404 || code == 400 || code == 422) {
            return 'Holiday information is not available for this birth year.';
        }
        // 5xx and anything unmapped.
        return 'We were able to validate your ID Number, but we could not retrieve the public holiday information at this time. Please try again later.';
    }
    
    
    
   
}