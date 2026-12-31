/**
 * Case trigger: lifecycle rules for every case, whoever changes it (agent, AI triage, email, scheduler).
 */
public without sharing class CMS_CaseTriggerHandler {

    /** Set by code that updates cases itself, so the update does not start another triage. */
    public static Boolean skipTriage = false;

    public static void run() {
        if (Trigger.isBefore && Trigger.isInsert) beforeInsert((List<Case>) Trigger.new);
        if (Trigger.isAfter && Trigger.isInsert) afterInsert((List<Case>) Trigger.new);
        if (Trigger.isBefore && Trigger.isUpdate) beforeUpdate((List<Case>) Trigger.new, (Map<Id, Case>) Trigger.oldMap);
        if (Trigger.isAfter && Trigger.isUpdate) afterUpdate((List<Case>) Trigger.new, (Map<Id, Case>) Trigger.oldMap);
    }

    static void beforeInsert(List<Case> cases) {
        CMS_Category__mdt other = CMS_Settings.category('Other');
        for (Case c : cases) {
            if (c.Status == null) c.Status = 'New';
            c.CMS_Triage_Status__c = 'Pending';
            if (String.isBlank(c.CMS_Thread_Text__c) && String.isNotBlank(c.Description)) {
                c.CMS_Thread_Text__c = header(c.Origin == 'Phone' ? 'Call notes' : 'Customer (' + (c.Origin == null ? 'case' : c.Origin) + ')') + c.Description;
            }
            // Default SLA until triage sets the category's.
            if (other != null && c.CMS_First_Response_Due__c == null) {
                c.CMS_First_Response_Due__c = CMS_Settings.addHours(System.now(), other.First_Response_Hours__c);
                c.CMS_Resolution_Due__c = CMS_Settings.addHours(System.now(), other.Resolution_Hours__c);
            }
            if (CMS_Rules.keywordOptOut(c.CMS_Thread_Text__c)) c.CMS_Opt_Out_Request__c = true;
        }
    }

    static void afterInsert(List<Case> cases) {
        List<Id> toTriage = new List<Id>();
        for (Case c : cases) toTriage.add(c.Id);
        CMS_Rules.applyOptOut(cases);
        CMS_Rules.createComplaints(cases);
        if (!skipTriage) CMS_Triage.start(toTriage);
    }

    static void beforeUpdate(List<Case> cases, Map<Id, Case> old) {
        for (Case c : cases) {
            Case o = old.get(c.Id);
            if (c.Status != o.Status) {
                if (c.Status == 'Resolved') c.CMS_Resolved_On__c = System.now();
                if (c.Status == 'Reopened' && (o.Status == 'Resolved' || o.Status == 'Closed')) {
                    c.CMS_Reopen_Count__c = CMS_Settings.num(c.CMS_Reopen_Count__c, 0) + 1;
                    c.CMS_Resolved_On__c = null;
                    if (c.CMS_Reopen_Count__c >= 2) c.IsEscalated = true;     // second reopen escalates
                }
                if ((c.Status == 'Waiting on Customer' || c.Status == 'Resolved') && c.CMS_First_Responded_On__c == null) {
                    c.CMS_First_Responded_On__c = System.now();
                }
                if (c.Status == 'Closed' && c.CMS_Duplicate_Status__c != 'Confirmed'
                        && (String.isBlank(c.CMS_Resolution__c) || c.CMS_Root_Cause__c == null)) {
                    c.addError('Fill in Resolution and Root Cause before closing the case (use Resolve).');
                }
            }
            if (c.IsEscalated && !o.IsEscalated && c.Status != 'Closed' && c.Status != 'Resolved') c.Status = 'Escalated';
            if (c.CMS_Thread_Text__c != o.CMS_Thread_Text__c && CMS_Rules.keywordOptOut(newText(o.CMS_Thread_Text__c, c.CMS_Thread_Text__c))) {
                c.CMS_Opt_Out_Request__c = true;
            }
        }
    }

    static void afterUpdate(List<Case> cases, Map<Id, Case> old) {
        List<Case> optOut = new List<Case>(), complaint = new List<Case>(), escalated = new List<Case>(), fraud = new List<Case>();
        for (Case c : cases) {
            Case o = old.get(c.Id);
            if (c.CMS_Opt_Out_Request__c && !o.CMS_Opt_Out_Request__c) optOut.add(c);
            if (c.CMS_Opt_Out_Request__c && c.ContactId != o.ContactId) optOut.add(c);
            if (c.CMS_Complaint__c && !o.CMS_Complaint__c) complaint.add(c);
            if (c.IsEscalated && !o.IsEscalated) escalated.add(c);
            if (c.CMS_Fraud_Suspected__c && !o.CMS_Fraud_Suspected__c) fraud.add(c);
        }
        CMS_Rules.applyOptOut(optOut);
        CMS_Rules.createComplaints(complaint);
        if (!escalated.isEmpty()) CMS_Rules.notify(escalated, 'Case escalated');
        if (!fraud.isEmpty()) CMS_Rules.notify(fraud, 'Fraud suspected');
    }

    public static String header(String who) {
        return '--- ' + who + ', ' + System.now().format('yyyy-MM-dd HH:mm', 'America/New_York') + ' ET ---\n';
    }

    static String newText(String before, String after) {
        if (after == null) return '';
        if (before != null && after.startsWith(before)) return after.substring(before.length());
        return after;
    }
}
