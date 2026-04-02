trigger SessionEventsTrigger on send2crm__s2cSessionEvents__c (after insert, after update) {
    // Pass to handler to extract page view data.
    PageViewQueueable.handleSessionEvents(Trigger.new, Trigger.oldMap);
}