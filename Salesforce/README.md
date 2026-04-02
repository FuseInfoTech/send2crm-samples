# Send2CRM Salesforce samples

## Page View recording

```
sf project deploy start --manifest packages/pageviews.xml
```

This example uses a trigger on the `send2crm__s2cSessionEvents__c` object to extract page views from the JSON event data and store them in a custom sObject.

* Custom object: `PageView__c`. Note this has a master-detail relationship to visitors, and an optional lookup relationship to sessions. This not only offers flexibility in related lists and reporting, but also allows records to be retained if sessions are deleted.
* Apex class: `PageViewQueueable`. Handles all parsing and storing of page views, including static trigger handler method to launch. Queuable used to minimize impact on Send2CRM API operations.
* Apex trigger: `SessionEventsTrigger`. Reacts to new and updated session events records.
* Apex class: `PageViewQueueable_Test`. Tests for the above class and trigger.
