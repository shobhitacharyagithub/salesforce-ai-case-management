/**
 * The plain rules (no AI): priority bumps, SLA dates, routing to queues, escalation, the complaints register,
 * SMS opt-out on the Contact, keyword opt-out check, and bell notifications.
 */
public without sharing class CMS_Rules {

    public class Route {
        public String queue;
        public String reason;
    }

    /** Called by triage with the case as it will be after the AI values (merged) and the update to fill in (u). */
    public static void applyAfterTriage(Case merged, Case u, Boolean firstTriage, Set<String> overridden) {
        CMS_Setting__mdt s = CMS_Settings.get();
        Decimal threshold = CMS_Settings.num(s.Escalation_Threshold__c, 70).intValue();
        Decimal risk = CMS_Settings.num(merged.CMS_Escalation_Risk__c, 0).intValue();
        List<String> notes = new List<String>();

        // Priority: the AI's, raised to High by the rules.
        String priority = merged.CMS_AI_Priority__c == null ? 'Medium' : merged.CMS_AI_Priority__c;
        String why = 'AI suggestion';
        if (merged.CMS_Fraud_Suspected__c) { priority = 'High'; why = 'fraud suspected'; }
        else if (merged.CMS_Bereavement__c) { priority = 'High'; why = 'bereavement'; }
        else if (risk >= threshold) { priority = 'High'; why = 'escalation risk ' + risk + ' >= ' + threshold; }
        if (overridden.contains('Priority')) {
            notes.add('Priority ' + merged.Priority + ' (set by an agent).');
        } else {
            u.Priority = priority;
            notes.add('Priority ' + priority + ' (' + why + ').');
        }

        // SLA dates from the category (fraud uses the fraud category's hours).
        CMS_Category__mdt cat = CMS_Settings.category(merged.CMS_Fraud_Suspected__c ? 'Fraud & Identity' : merged.CMS_Category__c);
        if (cat != null && merged.CMS_First_Responded_On__c == null) {
            u.CMS_First_Response_Due__c = CMS_Settings.addHours(merged.CreatedDate, cat.First_Response_Hours__c);
        }
        if (cat != null) u.CMS_Resolution_Due__c = CMS_Settings.addHours(merged.CreatedDate, cat.Resolution_Hours__c);

        // Routing: on the first triage, or while the case still sits in a queue.
        Route r = route(merged);
        Boolean inQueue = merged.OwnerId != null && String.valueOf(merged.OwnerId).startsWith('00G');
        Id queueId = CMS_Settings.queues().get(r.queue);
        if ((firstTriage || inQueue) && queueId != null) {
            if (merged.OwnerId != queueId) u.OwnerId = queueId;
            notes.add('Queue ' + CMS_Settings.queueLabel(r.queue) + ' (' + r.reason + ').');
        } else {
            notes.add('Not re-routed: the case is assigned to a person.');
        }

        // Escalation.
        if (risk >= threshold && !merged.IsEscalated) {
            u.IsEscalated = true;
            notes.add('Escalated: escalation risk ' + risk + ' is at or above ' + threshold + '.');
        }
        if (merged.Status == 'New') u.Status = 'Triaged';
        u.CMS_Routing_Note__c = String.join(notes, '\n');
    }

    /** Which queue a case belongs in, and why. Flags win over the category. */
    public static Route route(Case c) {
        CMS_Setting__mdt s = CMS_Settings.get();
        Decimal threshold = CMS_Settings.num(s.Escalation_Threshold__c, 70);
        Route r = new Route();
        if (c.CMS_Fraud_Suspected__c) { r.queue = 'CMS_Fraud'; r.reason = 'fraud suspected'; }
        else if (c.CMS_Bereavement__c) { r.queue = 'CMS_Hardship'; r.reason = 'bereavement'; }
        else if (c.CMS_Hardship__c) { r.queue = 'CMS_Hardship'; r.reason = 'financial hardship'; }
        else if (c.CMS_Vulnerable__c) { r.queue = 'CMS_Hardship'; r.reason = 'vulnerable customer'; }
        else if (c.CMS_Complaint__c) { r.queue = 'CMS_Complaints'; r.reason = 'complaint'; }
        else if (CMS_Settings.num(c.CMS_Escalation_Risk__c, 0) >= threshold) { r.queue = 'CMS_Complaints'; r.reason = 'high escalation risk'; }
        else {
            CMS_Category__mdt cat = CMS_Settings.category(c.CMS_Category__c);
            r.queue = cat == null || String.isBlank(cat.Queue__c) ? 'CMS_General' : cat.Queue__c;
            r.reason = 'category ' + (c.CMS_Category__c == null ? 'Other' : c.CMS_Category__c);
        }
        return r;
    }

    static final Pattern OPT_OUT = Pattern.compile(
        '(?i)\\b(stop|quit|cease|no more)\\s+(texting|text messages|texts|messaging|calling|contacting|emailing)\\b'
        + '|\\b(do not|don\'t|dont|never)\\s+(text|call|contact|message|email)\\s+me\\b'
        + '|\\btake me off\\b|\\bremove me from\\b|\\bunsubscribe\\b|\\bopt(\\s|-)?out\\b'
    );

    /** A cheap safety net next to the AI: common opt-out wording. */
    public static Boolean keywordOptOut(String text) {
        return String.isNotBlank(text) && OPT_OUT.matcher(text).find();
    }

    /** Opts the case's Contact out of SMS. A person can reverse it on the Contact. */
    public static void applyOptOut(List<Case> cases) {
        Map<Id, Contact> updates = new Map<Id, Contact>();
        for (Case c : cases) {
            if (c.ContactId == null || !c.CMS_Opt_Out_Request__c) continue;
            updates.put(c.ContactId, new Contact(Id = c.ContactId, CMS_SMS_Opt_Out__c = true, CMS_Opt_Out_On__c = System.now(),
                CMS_Opt_Out_Source__c = ('Case ' + c.CaseNumber + ': customer asked to stop contact').left(255)));
        }
        for (Contact existing : [SELECT Id FROM Contact WHERE Id IN :updates.keySet() AND CMS_SMS_Opt_Out__c = true]) {
            updates.remove(existing.Id);     // keep the first opt-out date
        }
        if (!updates.isEmpty()) update updates.values();
    }

    /** One complaints-register record per case flagged as a complaint. */
    public static void createComplaints(List<Case> cases) {
        Set<Id> ids = new Set<Id>();
        for (Case c : cases) if (c.CMS_Complaint__c) ids.add(c.Id);
        if (ids.isEmpty()) return;
        for (CMS_Complaint__c k : [SELECT Case__c FROM CMS_Complaint__c WHERE Case__c IN :ids]) ids.remove(k.Case__c);
        if (ids.isEmpty()) return;
        CMS_Setting__mdt s = CMS_Settings.get();
        List<CMS_Complaint__c> rows = new List<CMS_Complaint__c>();
        for (Case c : [SELECT Id, ContactId, CreatedDate, Subject, CMS_Category__c, CMS_Flag_Evidence__c FROM Case WHERE Id IN :ids]) {
            Date received = c.CreatedDate.date();
            rows.add(new CMS_Complaint__c(
                Case__c = c.Id, Contact__c = c.ContactId, Status__c = 'Open', Received_On__c = received,
                Acknowledge_Due__c = CMS_Settings.addBusinessDays(received, CMS_Settings.num(s.Complaint_Ack_Days__c, 5).intValue()),
                Final_Response_Due__c = CMS_Settings.addBusinessDays(received, CMS_Settings.num(s.Complaint_Final_Days__c, 15).intValue()),
                Category__c = c.CMS_Category__c, Summary__c = complaintSummary(c)
            ));
        }
        insert rows;
    }

    static String complaintSummary(Case c) {
        String s = c.Subject == null ? '' : c.Subject;
        try {
            Map<String, Object> ev = (Map<String, Object>) JSON.deserializeUntyped(c.CMS_Flag_Evidence__c);
            Map<String, Object> f = (Map<String, Object>) ev.get('complaint');
            if (f != null && String.isNotBlank((String) f.get('quote'))) s += '\nCustomer: "' + f.get('quote') + '"';
        } catch (Exception e) {
            // no evidence yet (flag set by an agent)
        }
        return s.left(32000);
    }

    /** Bell notification to the case owner (a person or a queue). Never fails the transaction. */
    public static void notify(List<Case> cases, String title) {
        List<CustomNotificationType> types = [SELECT Id FROM CustomNotificationType WHERE DeveloperName = 'CMS_Case_Alert' LIMIT 1];
        if (types.isEmpty()) return;
        for (Case c : cases) {
            try {
                Messaging.CustomNotification n = new Messaging.CustomNotification();
                n.setNotificationTypeId(types[0].Id);
                n.setTitle((title + ': case ' + c.CaseNumber).left(250));
                n.setBody((c.Subject == null ? 'Open the case for details.' : c.Subject).left(750));
                n.setTargetId(c.Id);
                n.send(new Set<String>{ String.valueOf(c.OwnerId) });
            } catch (Exception e) {
                System.debug(LoggingLevel.WARN, 'CMS notification failed: ' + e.getMessage());
            }
        }
    }
}
