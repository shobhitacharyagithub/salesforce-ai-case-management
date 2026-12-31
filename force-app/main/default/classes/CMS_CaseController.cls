/**
 * Server side of the agent console components: triage panel, duplicates, summary, reply assistant,
 * call notes, escalation and the resolve (closure check) screen.
 */
public with sharing class CMS_CaseController {

    // ---------- Triage panel ----------

    public class Flag {
        @AuraEnabled public String key;
        @AuraEnabled public String label;
        @AuraEnabled public String item;
        @AuraEnabled public Boolean value;
        @AuraEnabled public Boolean aiValue;
        @AuraEnabled public String confidence;
        @AuraEnabled public String quote;
        @AuraEnabled public String reason;
        @AuraEnabled public String action;
    }

    public class Item {
        @AuraEnabled public Id id;
        @AuraEnabled public String item;
        @AuraEnabled public String aiValue;
        @AuraEnabled public String evidence;
        @AuraEnabled public String confidence;
        @AuraEnabled public String action;
        @AuraEnabled public String finalValue;
        @AuraEnabled public String overrideReason;
    }

    public class TriageView {
        @AuraEnabled public Case record;
        @AuraEnabled public String ownerName;
        @AuraEnabled public Boolean ownerIsQueue;
        @AuraEnabled public List<String> asks = new List<String>();
        @AuraEnabled public List<Flag> flags = new List<Flag>();
        @AuraEnabled public List<Item> items = new List<Item>();
        @AuraEnabled public Integer pending = 0;
        @AuraEnabled public List<String> categories;
        @AuraEnabled public Decimal threshold;
        @AuraEnabled public Decimal aiCost;
    }

    static final Map<String, String> FLAG_LABELS = new Map<String, String>{
        'complaint' => 'Complaint', 'hardship' => 'Financial hardship', 'bereavement' => 'Bereavement',
        'fraud' => 'Fraud suspected', 'opt_out' => 'Asked us to stop contact', 'vulnerable' => 'Vulnerable customer'
    };

    @AuraEnabled
    public static TriageView getTriage(Id caseId) {
        Case c = [
            SELECT Id, CaseNumber, Subject, Status, Priority, OwnerId, Owner.Name, IsEscalated, ContactId,
                   CMS_Category__c, CMS_Subcategory__c, CMS_AI_Priority__c, CMS_Sentiment__c, CMS_Escalation_Risk__c,
                   CMS_Escalation_Reason__c, CMS_Triage_Status__c, CMS_Triaged_On__c, CMS_Triage_Error__c, CMS_Routing_Note__c,
                   CMS_Account_Reference__c, CMS_Customer_Asks__c, CMS_Flag_Evidence__c, CMS_SLA_Breached__c,
                   CMS_First_Response_Due__c, CMS_Resolution_Due__c, CMS_First_Responded_On__c, CMS_AI_Cost_USD__c,
                   CMS_Complaint__c, CMS_Hardship__c, CMS_Bereavement__c, CMS_Fraud_Suspected__c, CMS_Opt_Out_Request__c, CMS_Vulnerable__c
            FROM Case WHERE Id = :caseId
        ];
        TriageView v = new TriageView();
        v.record = c;
        v.ownerName = c.Owner.Name;
        v.ownerIsQueue = String.valueOf(c.OwnerId).startsWith('00G');
        v.categories = CMS_Settings.categoryLabels();
        v.threshold = CMS_Settings.num(CMS_Settings.get().Escalation_Threshold__c, 70);
        v.aiCost = c.CMS_AI_Cost_USD__c;
        if (String.isNotBlank(c.CMS_Customer_Asks__c)) v.asks = c.CMS_Customer_Asks__c.split('\n');

        Map<String, Item> latest = new Map<String, Item>();
        for (CMS_AI_Decision__c d : [
            SELECT Id, Item__c, AI_Value__c, Evidence__c, Confidence__c, Agent_Action__c, Final_Value__c, Override_Reason__c
            FROM CMS_AI_Decision__c WHERE Case__c = :caseId AND Job__c = 'Triage' AND Agent_Action__c != 'Replaced'
            ORDER BY CreatedDate DESC, Name DESC
        ]) {
            if (latest.containsKey(d.Item__c)) continue;
            Item i = new Item();
            i.id = d.Id; i.item = d.Item__c; i.aiValue = d.AI_Value__c; i.evidence = d.Evidence__c; i.confidence = d.Confidence__c;
            i.action = d.Agent_Action__c; i.finalValue = d.Final_Value__c; i.overrideReason = d.Override_Reason__c;
            latest.put(d.Item__c, i);
            if (d.Agent_Action__c == 'Pending') v.pending++;
        }
        for (String item : new List<String>{ 'Category', 'Priority', 'Sentiment', 'Escalation risk' }) {
            if (latest.containsKey(item)) v.items.add(latest.get(item));
        }

        Map<String, Object> evidence = new Map<String, Object>();
        if (String.isNotBlank(c.CMS_Flag_Evidence__c)) {
            try { evidence = (Map<String, Object>) JSON.deserializeUntyped(c.CMS_Flag_Evidence__c); } catch (Exception e) { evidence = new Map<String, Object>(); }
        }
        for (String k : CMS_Triage.FLAG_KEYS) {
            Flag f = new Flag();
            f.key = k;
            f.label = FLAG_LABELS.get(k);
            f.item = CMS_Triage.FLAG_ITEMS.get(k);
            f.value = (Boolean) c.get(CMS_Triage.FLAG_FIELDS.get(k));
            Map<String, Object> e = evidence.get(k) instanceof Map<String, Object> ? (Map<String, Object>) evidence.get(k) : null;
            if (e != null) {
                f.aiValue = e.get('value') == true;
                f.confidence = (String) e.get('confidence');
                f.quote = (String) e.get('quote');
                f.reason = (String) e.get('reason');
            }
            if (k == 'opt_out' && evidence.containsKey('opt_out_rule') && f.aiValue != true) {
                f.reason = 'Found by the opt-out keyword rule' + (String.isBlank(f.reason) ? '.' : '. AI: ' + f.reason);
            }
            Item i = latest.get(f.item);
            f.action = i == null ? null : i.action;
            v.flags.add(f);
        }
        return v;
    }

    @AuraEnabled
    public static TriageView acceptAll(Id caseId) {
        List<CMS_AI_Decision__c> rows = [SELECT Id, AI_Value__c FROM CMS_AI_Decision__c WHERE Case__c = :caseId AND Job__c = 'Triage' AND Agent_Action__c = 'Pending'];
        for (CMS_AI_Decision__c d : rows) {
            d.Agent_Action__c = 'Accepted';
            d.Final_Value__c = d.AI_Value__c;
            d.Decided_By__c = UserInfo.getUserId();
            d.Decided_On__c = System.now();
        }
        update rows;
        return getTriage(caseId);
    }

    /** The agent changes one AI value (category, priority, sentiment, escalation risk or a flag), with a reason. */
    @AuraEnabled
    public static TriageView overrideItem(Id caseId, String item, String value, String reason) {
        if (String.isBlank(reason)) throw new AuraHandledException('Please give a reason for the change.');
        Case c = [SELECT Id, OwnerId, Status, IsEscalated, CMS_Category__c, CMS_Escalation_Risk__c, CMS_Complaint__c, CMS_Hardship__c,
                         CMS_Bereavement__c, CMS_Fraud_Suspected__c, CMS_Opt_Out_Request__c, CMS_Vulnerable__c, CMS_Routing_Note__c
                  FROM Case WHERE Id = :caseId];
        Case u = new Case(Id = caseId);
        if (item == 'Category') { u.CMS_Category__c = value; c.CMS_Category__c = value; }
        else if (item == 'Priority') u.Priority = value;
        else if (item == 'Sentiment') u.CMS_Sentiment__c = value;
        else if (item == 'Escalation risk') { u.CMS_Escalation_Risk__c = Decimal.valueOf(value); c.CMS_Escalation_Risk__c = u.CMS_Escalation_Risk__c; }
        else {
            String field;
            for (String k : CMS_Triage.FLAG_ITEMS.keySet()) if (CMS_Triage.FLAG_ITEMS.get(k) == item) field = CMS_Triage.FLAG_FIELDS.get(k);
            if (field == null) throw new AuraHandledException('Unknown item ' + item);
            u.put(field, value == 'Yes' || value == 'true');
            c.put(field, u.get(field));
        }
        // Re-route while the case still sits in a queue.
        if (item != 'Priority' && item != 'Sentiment' && String.valueOf(c.OwnerId).startsWith('00G')) {
            CMS_Rules.Route r = CMS_Rules.route(c);
            Id q = CMS_Settings.queues().get(r.queue);
            if (q != null && q != c.OwnerId) {
                u.OwnerId = q;
                u.CMS_Routing_Note__c = 'Re-routed to ' + CMS_Settings.queueLabel(r.queue) + ' (' + r.reason + ') after an agent changed ' + item + '.';
            }
        }
        CMS_CaseTriggerHandler.skipTriage = true;
        update u;

        List<CMS_AI_Decision__c> rows = [SELECT Id FROM CMS_AI_Decision__c WHERE Case__c = :caseId AND Job__c = 'Triage' AND Item__c = :item
                                         AND Agent_Action__c != 'Replaced' ORDER BY CreatedDate DESC LIMIT 1];
        if (!rows.isEmpty()) {
            rows[0].Agent_Action__c = 'Overridden';
            rows[0].Final_Value__c = value;
            rows[0].Override_Reason__c = reason.left(32000);
            rows[0].Decided_By__c = UserInfo.getUserId();
            rows[0].Decided_On__c = System.now();
            update rows;
        }
        return getTriage(caseId);
    }

    @AuraEnabled
    public static void rerunTriage(Id caseId) {
        update new Case(Id = caseId, CMS_Triage_Status__c = 'Pending', CMS_Triage_Error__c = null);
        CMS_Triage.start(new List<Id>{ caseId });
    }

    // ---------- Duplicates ----------

    public class DuplicateView {
        @AuraEnabled public String status;
        @AuraEnabled public Id duplicateOf;
        @AuraEnabled public Decimal score;
        @AuraEnabled public List<CMS_DuplicateFinder.Match> matches;
    }

    @AuraEnabled
    public static DuplicateView getDuplicates(Id caseId) {
        Case c = [SELECT Id, CreatedDate, ContactId, SuppliedEmail, SuppliedPhone, Subject, Description, CMS_Thread_Text__c,
                         CMS_Account_Reference__c, CMS_Category__c, CMS_Duplicate_Status__c, CMS_Duplicate_Of__c, CMS_Duplicate_Score__c
                  FROM Case WHERE Id = :caseId];
        DuplicateView v = new DuplicateView();
        v.status = c.CMS_Duplicate_Status__c;
        v.duplicateOf = c.CMS_Duplicate_Of__c;
        v.score = c.CMS_Duplicate_Score__c;
        v.matches = CMS_DuplicateFinder.find(c, 3);
        return v;
    }

    /** Closes this case as a duplicate of the original and copies its conversation there. */
    @AuraEnabled
    public static void confirmDuplicate(Id caseId, Id originalId) {
        Case c = [SELECT Id, CaseNumber, CMS_Thread_Text__c, Description FROM Case WHERE Id = :caseId];
        Case o = [SELECT Id, CaseNumber, CMS_Thread_Text__c FROM Case WHERE Id = :originalId];
        CMS_CaseTriggerHandler.skipTriage = true;
        update new Case(Id = o.Id, CMS_Thread_Text__c = CMS_EmailHandler.append(o.CMS_Thread_Text__c,
            CMS_CaseTriggerHandler.header('Merged from duplicate case ' + c.CaseNumber) + (c.CMS_Thread_Text__c == null ? c.Description : c.CMS_Thread_Text__c)));
        update new Case(Id = caseId, CMS_Duplicate_Of__c = originalId, CMS_Duplicate_Status__c = 'Confirmed', ParentId = originalId,
            CMS_Resolution__c = 'Duplicate of case ' + o.CaseNumber + '; the conversation was copied there.', CMS_Root_Cause__c = 'Duplicate',
            Status = 'Closed');
    }

    @AuraEnabled
    public static void notDuplicate(Id caseId) {
        update new Case(Id = caseId, CMS_Duplicate_Status__c = 'Not Duplicate', CMS_Duplicate_Of__c = null);
    }

    // ---------- Summary and reply ----------

    @AuraEnabled
    public static CMS_Generator.Output refreshSummary(Id caseId) {
        CMS_Generator.Output o = CMS_Generator.generate(caseId, 'Summary');      // callout first, DML after
        update new Case(Id = caseId, CMS_Summary__c = o.text == null ? null : o.text.left(32000), CMS_Summary_On__c = System.now(),
                        CMS_Summary_Source__c = o.provider);
        insert log(caseId, 'Summary', 'Summary', o);
        return o;
    }

    @AuraEnabled
    public static void saveHint(Id caseId, String replyHint) {
        update new Case(Id = caseId, CMS_Reply_Hint__c = replyHint == null ? null : replyHint.left(32000));
    }

    public class Draft {
        @AuraEnabled public String text;
        @AuraEnabled public String provider;
        @AuraEnabled public String note;
        @AuraEnabled public Id decisionId;
        @AuraEnabled public String toAddress;
        @AuraEnabled public String subject;
    }

    @AuraEnabled
    public static Draft draftReply(Id caseId) {
        CMS_Generator.Output o = CMS_Generator.generate(caseId, 'Reply');
        CMS_AI_Decision__c d = log(caseId, 'Reply', 'Reply', o);
        insert d;
        Case c = [SELECT CaseNumber, Subject, SuppliedEmail, Contact.Email FROM Case WHERE Id = :caseId];
        Draft r = new Draft();
        r.text = o.text; r.provider = o.provider; r.note = o.note; r.decisionId = d.Id;
        r.toAddress = c.Contact != null && c.Contact.Email != null ? c.Contact.Email : c.SuppliedEmail;
        r.subject = replySubject(c);
        return r;
    }

    @AuraEnabled
    public static String replyAddress(Id caseId) {
        Case c = [SELECT SuppliedEmail, Contact.Email FROM Case WHERE Id = :caseId];
        return c.Contact != null && c.Contact.Email != null ? c.Contact.Email : c.SuppliedEmail;
    }

    /** Sends the agent's (possibly edited) reply by email and records it on the case. */
    @AuraEnabled
    public static void sendReply(Id caseId, String body, Id decisionId) {
        if (String.isBlank(body)) throw new AuraHandledException('The reply is empty.');
        Case c = [SELECT Id, CaseNumber, Subject, Status, SuppliedEmail, Contact.Email, CMS_Thread_Text__c FROM Case WHERE Id = :caseId];
        String to = c.Contact != null && c.Contact.Email != null ? c.Contact.Email : c.SuppliedEmail;
        if (String.isBlank(to)) throw new AuraHandledException('The case has no customer email address.');
        String subject = replySubject(c);
        Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
        m.setToAddresses(new List<String>{ to });
        m.setSubject(subject);
        m.setPlainTextBody(body);
        String replyTo = intakeAddress();
        if (replyTo != null) m.setReplyTo(replyTo);
        m.setSaveAsActivity(false);
        try {
            Messaging.sendEmail(new List<Messaging.SingleEmailMessage>{ m });
        } catch (Exception e) {
            throw new AuraHandledException('The email could not be sent: ' + e.getMessage());
        }
        insert new EmailMessage(ParentId = caseId, Incoming = false, ToAddress = to, Subject = subject, TextBody = body,
                                Status = '3', MessageDate = System.now(), FromName = UserInfo.getName());
        Case u = new Case(Id = caseId, CMS_Thread_Text__c = CMS_EmailHandler.append(c.CMS_Thread_Text__c,
            CMS_CaseTriggerHandler.header('Agent reply by ' + UserInfo.getName()) + body));
        if (c.Status != 'Resolved' && c.Status != 'Closed') u.Status = 'Waiting on Customer';
        CMS_CaseTriggerHandler.skipTriage = true;
        update u;
        markReply(decisionId, body);
    }

    static void markReply(Id decisionId, String sent) {
        if (decisionId == null) return;
        List<CMS_AI_Decision__c> rows = [SELECT Id, AI_Value__c FROM CMS_AI_Decision__c WHERE Id = :decisionId];
        if (rows.isEmpty()) return;
        CMS_AI_Decision__c d = rows[0];
        Boolean same = d.AI_Value__c != null && d.AI_Value__c.normalizeSpace() == sent.normalizeSpace();
        d.Agent_Action__c = same ? 'Accepted' : 'Overridden';
        d.Final_Value__c = sent.left(32000);
        if (!same) d.Override_Reason__c = 'Agent edited the draft before sending.';
        d.Decided_By__c = UserInfo.getUserId();
        d.Decided_On__c = System.now();
        update d;
    }

    static String replySubject(Case c) {
        String s = c.Subject == null ? 'Your case' : c.Subject.replaceAll('(?i)\\s*\\[Case #\\d+\\]', '');
        if (!s.toLowerCase().startsWith('re:')) s = 'Re: ' + s;
        return (s + ' [Case #' + c.CaseNumber + ']').left(255);
    }

    @TestVisible
    static String intakeAddress() {
        List<EmailServicesAddress> a = [SELECT LocalPart, EmailDomainName FROM EmailServicesAddress
                                        WHERE Function.FunctionName = 'CMS_Email_Intake' AND IsActive = true LIMIT 1];
        return a.isEmpty() ? null : a[0].LocalPart + '@' + a[0].EmailDomainName;
    }

    static CMS_AI_Decision__c log(Id caseId, String job, String item, CMS_Generator.Output o) {
        return new CMS_AI_Decision__c(
            Case__c = caseId, Job__c = job, Item__c = item, Provider__c = o.provider, Model__c = o.model,
            AI_Value__c = o.text == null ? null : o.text.left(32000), Evidence__c = o.note,
            Agent_Action__c = 'Pending', Run_On__c = System.now(),
            Input_Tokens__c = o.inputTokens, Output_Tokens__c = o.outputTokens, Cost_USD__c = o.cost
        );
    }

    // ---------- Call notes, escalation, reopen ----------

    @AuraEnabled
    public static void logCall(Id caseId, String notes, String direction) {
        if (String.isBlank(notes)) throw new AuraHandledException('Write what was said on the call.');
        Case c = [SELECT Id, ContactId, CMS_Thread_Text__c, Status FROM Case WHERE Id = :caseId];
        insert new Task(WhatId = caseId, WhoId = c.ContactId, Subject = direction + ' call', Description = notes.left(32000),
                        Status = 'Completed', Priority = 'Normal', TaskSubtype = 'Call', ActivityDate = Date.today());
        Case u = new Case(Id = caseId, CMS_Triage_Status__c = 'Pending',
            CMS_Thread_Text__c = CMS_EmailHandler.append(c.CMS_Thread_Text__c,
                CMS_CaseTriggerHandler.header(direction + ' call notes by ' + UserInfo.getName()) + notes));
        if (direction == 'Inbound') u.CMS_Last_Customer_Reply__c = System.now();
        if (direction == 'Outbound' && c.Status != 'Resolved' && c.Status != 'Closed') u.Status = 'Waiting on Customer';
        if (direction == 'Inbound' && c.Status == 'Resolved') u.Status = 'Reopened';
        CMS_CaseTriggerHandler.skipTriage = true;
        update u;
        CMS_Triage.start(new List<Id>{ caseId });
    }

    @AuraEnabled
    public static void escalate(Id caseId, String reason) {
        if (String.isBlank(reason)) throw new AuraHandledException('Please give a reason for the escalation.');
        Case c = [SELECT CMS_Routing_Note__c FROM Case WHERE Id = :caseId];
        update new Case(Id = caseId, IsEscalated = true, Status = 'Escalated',
            CMS_Routing_Note__c = ((c.CMS_Routing_Note__c == null ? '' : c.CMS_Routing_Note__c + '\n')
                + 'Escalated by ' + UserInfo.getName() + ': ' + reason).left(32000));
    }

    @AuraEnabled
    public static void reopen(Id caseId) {
        update new Case(Id = caseId, Status = 'Reopened');
    }

    @AuraEnabled
    public static void setStatus(Id caseId, String status) {
        if (status == 'Resolved' || status == 'Closed') throw new AuraHandledException('Use Resolve so the closure check runs.');
        update new Case(Id = caseId, Status = status);
    }

    // ---------- Resolve ----------

    @AuraEnabled
    public static CMS_ClosureCheck.Result runClosureCheck(Id caseId, String resolution, String rootCause) {
        return CMS_ClosureCheck.run(caseId, resolution, rootCause);
    }

    @AuraEnabled
    public static void resolve(Id caseId, String resolution, String rootCause, String checkJson) {
        CMS_ClosureCheck.Result r = (CMS_ClosureCheck.Result) JSON.deserialize(checkJson, CMS_ClosureCheck.Result.class);
        if (String.isBlank(resolution) || String.isBlank(rootCause)) throw new AuraHandledException('Resolution and Root Cause are required.');
        String notes = '';
        if (r.aiNote != null) notes += r.aiNote + '\n';
        for (String w : r.warnings) notes += '- ' + w + '\n';
        update new Case(Id = caseId, Status = 'Resolved', CMS_Resolution__c = resolution.left(32000), CMS_Root_Cause__c = rootCause,
                        CMS_Closure_Check__c = r.warnings.isEmpty() ? 'Pass' : 'Warnings', CMS_Closure_Notes__c = notes.left(32000));
        if (r.aiRan) {
            List<String> asks = new List<String>();
            for (CMS_ClosureCheck.Ask a : r.asks) asks.add((a.answered ? '[answered] ' : '[NOT answered] ') + a.ask);
            insert new CMS_AI_Decision__c(
                Case__c = caseId, Job__c = 'Closure Check', Item__c = 'Ready to resolve', Provider__c = 'Claude', Model__c = r.model,
                AI_Value__c = (r.warnings.isEmpty() ? 'Ready' : 'Warnings: ' + r.warnings.size()) + '\n' + String.join(asks, '\n'),
                Evidence__c = r.aiNote, Agent_Action__c = r.warnings.isEmpty() ? 'Accepted' : 'Overridden',
                Override_Reason__c = r.warnings.isEmpty() ? null : 'Resolved despite the warnings.',
                Decided_By__c = UserInfo.getUserId(), Decided_On__c = System.now(), Run_On__c = System.now(),
                Input_Tokens__c = r.inputTokens, Output_Tokens__c = r.outputTokens, Cost_USD__c = r.cost
            );
        }
    }
}
