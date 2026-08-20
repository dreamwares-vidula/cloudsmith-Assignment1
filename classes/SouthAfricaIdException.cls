/**
 * Application exception carrying a message that is safe to show an end user.
 *
 * Standard Apex exception text (and anything a DmlException or CalloutException
 * produces) can leak field names, record ids and endpoint detail. Every layer
 * below the controller therefore wraps such failures in this type with a
 * pre-vetted userMessage; SouthAfricaIdController surfaces that verbatim and
 * falls back to a generic string for any other Exception subclass.
 *
 * @see SouthAfricaIdController
 */
public with sharing class SouthAfricaIdException extends Exception {
    /** Text intended for display in the UI. Must not contain internal detail. */
    public String userMessage { get; private set; }

    /**
     * Short internal reason code, e.g. 'CONFIG', 'JSON', 'DML'. Used for
     * logging and for South_Africa_ID_Record__c.API_Error_Message__c; never
     * shown to the user.
     */
    public String errorCode { get; private set; }

    /**
     * @param errorCode   short internal reason code
     * @param userMessage display-safe text; also becomes getMessage()
     */
    public SouthAfricaIdException(String errorCode, String userMessage) {
        this.errorCode = errorCode;
        this.userMessage = userMessage;
        // Apex requires an explicit setMessage() when a custom constructor is
        // declared, otherwise getMessage() returns null and the stack trace in
        // the debug log is unusable.
        this.setMessage(userMessage);
    }
}