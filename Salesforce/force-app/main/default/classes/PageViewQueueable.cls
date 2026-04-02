/**
 * @description Processes Send2CRM session event data and generates custom PageView__c records for page views.
 * @author K Tompson
 * @since January 2026
 */
public without sharing class PageViewQueueable implements Queueable {
    
    //#region Members
    
    /**
     * @description The send2crm__s2cSessionEvents__c record Ids to process.
     */
    private Set<Id> recordIds;

    //#endregion

    //#region Trigger Handlers
    
    /**
     * @description Trigger handler to process new and updated session event data.
     * @param events Send2CRM session event data records.
     * @param oldMap Previous values.
     */
    public static void handleSessionEvents(List<send2crm__s2cSessionEvents__c> events, Map<Id, send2crm__s2cSessionEvents__c> oldMap) {
        // Important: this handler will be called during Send2CRM API visitor updates.
        //  It should have minimal performance impact, and avoid causing exceptions that would block saving the session data.
        
        if (Limits.getQueueableJobs() >= Limits.getLimitQueueableJobs()) {
            // Do not run if queuable limits exceeded.
            System.debug(LoggingLevel.ERROR, 'Queueable limits exceeded, unable to process page views from session events.');
            return;
        }
        
        // Build list of Ids for records where the event data has changed.
        Set<Id> changedIds = new Set<Id>();
        for (send2crm__s2cSessionEvents__c ev : events) {
            if (ev.send2crm__EventData__c != oldMap?.get(ev.Id)?.send2crm__EventData__c) {
                changedIds.add(ev.Id);
            }
        }
        if (!changedIds.isEmpty()) {
            // Run as Queuable to avoid performance impact on Send2CRM API operation.
            System.enqueueJob(new PageViewQueueable(changedIds));
        }
    }

    //#endregion

    //#region Constructors
    
    public PageViewQueueable(Set<Id> sessionEventsIds) {
        recordIds = sessionEventsIds;
    }

    //#endregion

    //#region Queueable Implementation
    
    public void execute(QueueableContext context) {
        // Parse page view events from the stored JSON data.
        Map<Id, SessionData> pagesBySession = getSessionPageData();

        // Previously saved custom objects for individual page views, for the same sessions.
        Map<Id, List<String>> existingPagesBySession = getExistingPageViews(pagesBySession.keySet());

        List<PageView__c> pagesToInsert = new List<PageView__c>();
        for (SessionData sess : pagesBySession.values()) {
            List<String> existingPages = existingPagesBySession.get(sess.sessionId);

            for (EventData page : sess.events) {
                String tsToCompare = getTimestampToCompare(page.timestamp);
                if (existingPages == null || !existingPages.contains(tsToCompare)) {
                    // Based on session and timestamp keys, we haven't recorded this page view yet.
                    pagesToInsert.add(new PageView__c(
                        Visitor__c = sess.visitorId,
                        Session__c = sess.sessionId,
                        Name = page.title,
                        Timestamp__c = page.timestamp,
                        Location__c = page.href,
                        Referrer__c = String.isNotBlank(page.referrer) ? page.referrer : null
                    ));
                }
            }
        }

        if (!pagesToInsert.isEmpty()) {
            // Insert new page view records, do not block save if some records fail.
            List<Database.SaveResult> results = Database.insert(pagesToInsert, false);
            for (Database.SaveResult result : results) {
                if (!result.isSuccess()) {
                    System.debug(LoggingLevel.ERROR, 'Failed to insert ' + PageView__c.sObjectType.toString() + '.');
                    System.debug(LoggingLevel.ERROR, result.getErrors());
                }
            }
        }
    }

    //#endregion

    //#region Private Methods

    /**
     * @description Load existing custom page view records.
     * @param sessionIds Ids of sessions (send2crm__s2cSession__c) to match.
     * @return Timestamps of existing PageView__c records, in groups keyed by session Id.
     */
    private Map<Id, List<String>> getExistingPageViews(Set<Id> sessionIds) {
        Map<Id, List<String>> existingPagesBySession = new Map<Id, List<String>>();

        // Load all existing page view records for the applicable Session(s).
        List<PageView__c> pages = [SELECT Session__c, Timestamp__c FROM PageView__c WHERE Session__c IN :sessionIds];
        for (PageView__c page : pages) {
            if (!existingPagesBySession.containsKey(page.Session__c)) {
                // Key each list by Session Id.
                existingPagesBySession.put(page.Session__c, new List<String>());
            }
            // Use timestamp as a key to indicate the page view is already recorded. Serialize to JSON string.
            existingPagesBySession.get(page.Session__c).add(JSON.serialize(page.Timestamp__c).replace('"', ''));
        }
        return existingPagesBySession;
    }

    /**
     * @description Parse page view events from raw Send2CRM session data.
     * @return Custom object model instances keyed by session Id.
     */
    private Map<Id, SessionData> getSessionPageData() {
        // Load event data from the Send2CRM records by Id.
        List<send2crm__s2cSessionEvents__c> events = [
            SELECT send2crm__Session__c, send2crm__Session__r.send2crm__Visitor__c, send2crm__EventData__c
            FROM send2crm__s2cSessionEvents__c WHERE Id IN :recordIds
        ];
        
        Map<Id, SessionData> pageSessionData = new Map<Id, SessionData>();
        for (send2crm__s2cSessionEvents__c e : events) {
            try {
                // Deserialize Send2CRM event structure; unfortunately "time" is a reserved word in Apex so do a quick-and-dirty replace first.
                String eventJson = e.send2crm__EventData__c.replace('"time":', '"timestamp":');
                SessionData data = (SessionData)JSON.deserialize(eventJson, SessionData.class);
                // Remove all events that are not page views.
                data.removeNotPageViews();

                if (!data.events.isEmpty()) {
                    // Add Session and Visitor Id values for convenience.
                    data.sessionId = e.send2crm__Session__c;
                    data.visitorId = e.send2crm__Session__r.send2crm__Visitor__c;
                    
                    // send2crm__s2cSessionEvents__c is 1:1 with send2crm__s2cSession__c so we don't need to check before adding to map.
                    // The key is just for the convenience of the calling method, to use .keySet() to get a list of unique session Ids.
                    pageSessionData.put(e.send2crm__Session__c, data);
                }
            }
            catch (Exception ex) {
                // Don't block execution if events for a single session event fail to deserialize.
                System.debug(LoggingLevel.ERROR, 'Failed to parse event data from ' + send2crm__s2cSessionEvents__c.sObjectType.toString() + ' ' + e.Id + '.');
                System.debug(LoggingLevel.ERROR, ex);
            }
        }

        return pageSessionData;
    }

    /**
     * @description Get timestamp value for duplicate key comparison.
     * @param dtGmt The input value in GMT time zone.
     * @return String representation for comparison.
     */
    private String getTimestampToCompare(Datetime dtGmt) {
        // Remove milliseconds so it can be compared with values stored in SObjects.
        Datetime truncTimestamp =
            Datetime.newInstanceGmt(dtGmt.yearGmt(), dtGmt.monthGmt(), dtGmt.dayGmt(), dtGmt.hourGmt(), dtGmt.minuteGmt(), dtGmt.secondGmt());
        return JSON.serialize(truncTimestamp).replace('"', '');
    }

    //#endregion

    //#region JSON Data Models

    /**
     * @description Overall structure for the event data stored in send2crm__s2cSessionEvents__c.send2crm__EventData__c.
     */
    public class SessionData {
        /**
         * @description Array of events.
         */
        public List<EventData> events { get; set; }

        /**
         * @description Salesforce Id of visitor; for convenience in passing data, not included in JSON.
         */
        public Id visitorId { get; set; }

        /**
         * @description Salesforce Id of session; for convenience in passing data, not included in JSON.
         */
        public Id sessionId { get; set; }

        /**
         * @description Remove all session events that are not page views.
         */
        public void removeNotPageViews() {
            List<EventData> pageViews = new List<EventData>();
            for (EventData ev : events) {
                if (ev.isPage()) {
                    pageViews.add(ev);
                }
            }
            // Overwrite list.
            events = pageViews;
        }
    }

    /**
     * @description Structure for a single session event, specifically page views.
     */
    public class EventData {
        /**
         * @description The type of the event.
         */
        public String type { get; set; }

        /**
         * @description Date/time recorded when the event ocurred at the client.
         */
        public Datetime timestamp { get; set; }

        /**
         * @description Page title, if available.
         */
        public String title { get; set; }

        /**
         * @description The page URL.
         */
        public String href { get; set; }

        /**
         * @description HTTP referrer URL, if available.
         */
        public String referrer { get; set; }

        /**
         * @description Check if the event is a page view.
         * @return True for page view, otherwise false.
         */
        public Boolean isPage() {
            return type == 'PAGE';
        }
    }

    //#endregion

}