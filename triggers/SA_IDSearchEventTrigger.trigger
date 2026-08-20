/**
 * Applies the audit write that the publishing transaction could not.
 *
 * Platform event triggers run as the Automated Process user, which holds full
 * object access. That is the entire point of this hop: the public Experience
 * Cloud page runs as a guest user, and Salesforce will not allow Edit on any
 * object to be granted to a guest, so the guest transaction can only publish.
 *
 * Delegates immediately - the trigger is a routing hop, nothing else. The one
 * thing it does own is the outermost catch: applySearchEvents() handles the
 * failures it can name, and this backstop covers anything it cannot, because
 * an exception escaping a platform event trigger is retried nine more times
 * and takes the log entries down with it on every rollback.
 *
 * @see SouthAfricaIdService.applySearchEvents
 * @see ExceptionLogger
 * @see SA_ID_Search__e
 */
trigger SA_IDSearchEventTrigger on SA_ID_Search__e (after insert) {
    try {
        SouthAfricaIdService.applySearchEvents(Trigger.new);
    } catch (Exception ex) {
        ExceptionLogger.log(
            ExceptionLogger.entry(ExceptionLogger.CATEGORY_UNEXPECTED)
                .severity(ExceptionLogger.SEVERITY_CRITICAL)
                .source('SA_IDSearchEventTrigger', 'after insert')
                .thrown(ex)
                .message(
                    'Delivery of ' + Trigger.new.size() +
                    ' SA_ID_Search__e event(s) failed; those searches are not recorded.'
                )
                .context('eventCount', Trigger.new.size())
        );

        // Reached only when applySearchEvents() failed before its own flush.
        ExceptionLogger.flush();
    }
}