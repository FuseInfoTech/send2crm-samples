/**
 * @description Test class for PageViewQueueable.
 * @author K Tompson
 * @since February 2026
 */
@isTest
private class PageViewQueueable_Test {
    
    //#region Constants

    /**
     * @description Event type value for page views.
     */
    private static final String EVENTTYPE_PAGE = 'PAGE';

    //#endregion

    //#region Tests

    /**
     * @description Test recording a single new page view.
     */
    @isTest
    private static void testSinglePageView() {
        // Get test Session record Id.
        Id sessionId = [SELECT Id FROM send2crm__s2cSession__c LIMIT 1].Id;

        // Generate event data for a single page view.
        List<PageViewQueueable.EventData> pageViews = createEvents(1, 0, Datetime.now());
        send2crm__s2cSessionEvents__c sessionEvents = createEventsRecord(pageViews, sessionId);

        Test.startTest();

        // Insert new SessionEvents record with the serialized event data.
        insert sessionEvents;

        Test.stopTest();

        // Load the PageView__c record created by the queueable process.
        List<PageView__c> pageViewRecords = [SELECT Name, Session__c, Timestamp__c, Location__c, Referrer__c FROM PageView__c LIMIT 200];

        // There should be one record, since we only had a single page view.
        Assert.areEqual(1, pageViewRecords.size(), 'A single page view record should have been created');
        // Verify some of the values.
        Assert.areEqual(pageViews[0].title, pageViewRecords[0].Name, 'Name does not match');
        Assert.areEqual(sessionId, pageViewRecords[0].Session__c, 'Session does not match');
        Assert.areEqual(pageViews[0].timestamp, pageViewRecords[0].Timestamp__c, 'Timestamp__c does not match');
        Assert.areEqual(pageViews[0].href, pageViewRecords[0].Location__c, 'Location__c does not match');
        Assert.areEqual(pageViews[0].referrer, pageViewRecords[0].Referrer__c, 'Referrer__c does not match');
    }

    /**
     * @description Test recording multiple new page views, where some are malformed and cannot be parsed.
     */
    @isTest
    private static void testMultiplePageViewsWithErrors() {
        // Get test Visitor and Session record Ids.
        Id visitorId = [SELECT Id FROM send2crm__s2cVisitor__c LIMIT 1].Id;
        Id sessionId = [SELECT Id FROM send2crm__s2cSession__c LIMIT 1].Id;

        // Generate event data for three page views, and two custom events.
        List<PageViewQueueable.EventData> pageViews = createEvents(3, 2, Datetime.now());
        List<send2crm__s2cSessionEvents__c> sessionEvents = new List<send2crm__s2cSessionEvents__c> { createEventsRecord(pageViews, sessionId) };
        
        // Generate a second Session, and add event data.
        send2crm__s2cSession__c sess2 = createSession(visitorId);
        insert sess2;
        sessionEvents.add(createEventsRecord(createEvents(2, 1, Datetime.now()), sess2.Id));
        // Mangle the JSON for the second record so it cannot be parsed.
        sessionEvents[1].send2crm__EventData__c = sessionEvents[1].send2crm__EventData__c.replace('{', '(');

        Test.startTest();

        // Insert new SessionEvents records with the serialized event data.
        insert sessionEvents;

        Test.stopTest();

        // Load the PageView__c records created by the queueable process.
        List<PageView__c> pageViewRecords = [SELECT Session__c FROM PageView__c ORDER BY Timestamp__c LIMIT 200];

        // There should be 3 records only, for the page views on the first session.
        // The custom events are not stored, and the second session page views couldn't be parsed.
        Assert.areEqual(3, pageViewRecords.size(), 'Unexpected number of page view records created');
        // Verify that all page views belong to the first session.
        for (PageView__c pageView : pageViewRecords) {
            Assert.areEqual(sessionId, pageView.Session__c, 'Session does not match');
        }
    }

    /**
     * @description Test recording multiple new page views for the same session repeatedly.
     */
    @isTest
    private static void testAdditionalPageViews() {
        // Get test Visitor and Session record Ids.
        Id visitorId = [SELECT Id FROM send2crm__s2cVisitor__c LIMIT 1].Id;
        Id sessionId = [SELECT Id FROM send2crm__s2cSession__c LIMIT 1].Id;

        // Generate event data for three page views.
        List<PageViewQueueable.EventData> pageViews = createEvents(3, 0, Datetime.now());
        
        // Create PageView__c records for these directly.
        List<PageView__c> pagesToInsert = new List<PageView__c>();
        for (PageViewQueueable.EventData page : pageViews) {
            pagesToInsert.add(new PageView__c(
                Visitor__c = visitorId,
                Session__c = sessionId,
                Name = page.title,
                Timestamp__c = page.timestamp,
                Location__c = page.href,
                Referrer__c = page.referrer
            ));
        }
        insert pagesToInsert;
        
        // Add 3 additional page view events (after the first - timestamp is used for duplicate detection) and generate record for insert.
        pageViews.addAll(createEvents(3, 0, pageViews[2].timestamp.addSeconds(1)));
        send2crm__s2cSessionEvents__c sessionEvents = createEventsRecord(pageViews, sessionId);
        
        Test.startTest();

        // Insert new SessionEvents record with the serialized event data for both previously-stored and new page views.
        insert sessionEvents;

        Test.stopTest();

        // Load all PageView__c records.
        List<PageView__c> pageViewRecords = [SELECT Session__c FROM PageView__c ORDER BY Timestamp__c LIMIT 200];

        // There should be a total of 6 records only, the ones we inserted should not be duplicated.
        Assert.areEqual(6, pageViewRecords.size(), 'Unexpected number of page view records created');
    }

    //#endregion

    //#region Helper Methods

    /**
     * @description Helper method to create a SessionEvents record.
     * @param events Structured data for events to include.
     * @param sfSessionId The Salesforce Id of the Session record.
     * @return New/un-saved SessionEvents record.
     */
    private static send2crm__s2cSessionEvents__c createEventsRecord(List<PageViewQueueable.EventData> events, Id sfSessionId) {
        // Create record with serialized data, related to Session.
        return new send2crm__s2cSessionEvents__c(
            Name = UUID.randomUUID().toString(),
            send2crm__Session__c = sfSessionId,
            send2crm__EventData__c = createEventsJson(events)
        );
    }

    /**
     * @description Helper method to generate JSON for events data.
     * @param events Structured data for events to include.
     * @return String serialized event data in expected Send2CRM structure.
     */
    private static String createEventsJson(List<PageViewQueueable.EventData> events) {
        // Serialize event data with wrapper.
        PageViewQueueable.SessionData sess = new PageViewQueueable.SessionData();
        sess.events = events;
        return JSON.serialize(sess);
    }

    /**
     * @description Helper method to create simulated Send2CRM session event data.
     * @param pageCount Number of page views.
     * @param otherCount Number of other events.
     * @param startFrom Timestamp for first event.
     * @return Structured data for events.
     */
    private static List<PageViewQueueable.EventData> createEvents(Integer pageCount, Integer otherCount, Datetime startFrom) {
        List<PageViewQueueable.EventData> events = new List<PageViewQueueable.EventData>();
        
        // Add pageCount page view events with unique values.
        for (Integer pIdx = 0; pIdx < pageCount; pIdx++) {
            PageViewQueueable.EventData pageView = new PageViewQueueable.EventData();
            pageView.type = 'PAGE';
            pageView.href = 'https://example.com/about' + pIdx;
            pageView.referrer = pIdx == 0 ? 'https://example.com/home' : 'https://example.com/about' + (pIdx - 1);
            pageView.title = 'About Us ' + pIdx;
            pageView.timestamp = startFrom.addSeconds(pIdx);
            events.add(pageView);
        }

        // Add otherCount custom events.
        for (Integer eIdx = 0; eIdx < otherCount; eIdx++) {
            PageViewQueueable.EventData customEvent = new PageViewQueueable.EventData();
            customEvent.type = 'CUSTOM';
            customEvent.title = 'Custom Event ' + eIdx;
            customEvent.timestamp = Datetime.now().addSeconds(eIdx);
            events.add(customEvent);
        }

        return events;
    }

    /**
     * @description Helper method to create a new Session.
     * @param visitorId The Salesforce Id of the Visitor to reference.
     * @return New/un-saved Session record.
     */
    private static send2crm__s2cSession__c createSession(Id visitorId) {
        return new send2crm__s2cSession__c(
            send2crm__Visitor__c = visitorId,
            send2crm__Started__c = Datetime.now().addMinutes(-5),
            send2crm__Last_Seen__c = Datetime.now(),
            send2crm__Device__c = 'Test',
            send2crm__Web_Id__c = UUID.randomUUID().toString()
        );
    }

    //#endregion

    //#region Test Setup

    /**
     * @description Generate shared test data.
     */
    @TestSetup
    private static void makeData() {
        // Create a Lead as identifying object for Visitor.
        Lead ld = new Lead(FirstName = 'John', LastName = 'Smith', Email = 'jsmith@example.com', Company = 'TestCo');
        insert ld;
        System.debug('Created Lead with Id ' + ld.Id + '.');

        // Create associated Visitor via Send2CRM.
        send2crm__s2cVisitor__c visitor = send2crm.VisitorHelper.getVisitor(ld.Id, true);
        insert visitor;
        System.debug('Created Visitor with Id ' + visitor.Id + '.');
        
        // Create Session record.
        send2crm__s2cSession__c session = createSession(visitor.Id);
        insert session;
        System.debug('Created Session with Id ' + session.Id + '.');
    }

    //#endregion

}