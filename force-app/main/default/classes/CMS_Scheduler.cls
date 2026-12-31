/**
 * Hourly job: escalates open cases whose SLA is breached, closes cases that stayed Resolved
 * for the auto-close days without a customer reply, and starts triage for cases left Pending.
 * Schedule once:  System.schedule('CMS hourly', '0 0 * * * ?', new CMS_Scheduler());
 */
public without sharing class CMS_Scheduler implements Schedulable {

    public void execute(SchedulableContext ctx) {
        runNow();
    }

    public static void runNow() {
        Datetime now = System.now();
        List<Case> breached = [
            SELECT Id FROM Case
            WHERE IsClosed = false AND IsEscalated = false AND Status != 'Resolved'
              AND ((CMS_First_Responded_On__c = null AND CMS_First_Response_Due__c < :now) OR CMS_Resolution_Due__c < :now)
            LIMIT 200
        ];
        for (Case c : breached) c.IsEscalated = true;      // the trigger sets Status Escalated and notifies the owner
        update breached;

        Integer days = CMS_Settings.num(CMS_Settings.get().Auto_Close_Days__c, 7).intValue();
        Datetime cutoff = now.addDays(-days);
        List<Case> toClose = [
            SELECT Id FROM Case
            WHERE Status = 'Resolved' AND CMS_Resolved_On__c < :cutoff
              AND (CMS_Last_Customer_Reply__c = null OR CMS_Last_Customer_Reply__c < :cutoff)
            LIMIT 200
        ];
        for (Case c : toClose) c.Status = 'Closed';
        Database.update(toClose, false);      // a case missing resolution fields stays Resolved

        Datetime stuck = now.addMinutes(-10);
        List<Id> pending = new List<Id>();
        for (Case c : [SELECT Id FROM Case WHERE CMS_Triage_Status__c = 'Pending' AND LastModifiedDate < :stuck ORDER BY CreatedDate LIMIT 50]) {
            pending.add(c.Id);
        }
        CMS_Triage.start(pending);
    }
}
