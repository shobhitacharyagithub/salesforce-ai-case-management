/**
 * Email intake (Apex Email Service "CMS_Email_Intake"): a new email becomes a Case (Origin Email) and is triaged.
 * A reply whose subject carries "[Case #00001234]" is added to that case: a Resolved case is reopened,
 * a Waiting on Customer case goes back to In Progress, and triage runs again on the new text.
 * A reply to a Closed case opens a new follow-up case linked to it.
 */
global without sharing class CMS_EmailHandler implements Messaging.InboundEmailHandler {

    static final Pattern CASE_TAG = Pattern.compile('(?i)\\[Case #(\\d{5,10})\\]');

    global Messaging.InboundEmailResult handleInboundEmail(Messaging.InboundEmail email, Messaging.InboundEnvelope envelope) {
        Messaging.InboundEmailResult result = new Messaging.InboundEmailResult();
        result.success = true;
        try {
            receive(email);
        } catch (Exception e) {
            result.success = false;
            result.message = 'Your email could not be received. Please call us or try again later.';
        }
        return result;
    }

    @TestVisible
    static Id receive(Messaging.InboundEmail email) {
        String body = bodyText(email);
        Case existing = taggedCase(email.subject);
        if (existing != null && existing.Status != 'Closed') {
            Case u = new Case(Id = existing.Id,
                CMS_Thread_Text__c = (append(existing.CMS_Thread_Text__c, CMS_CaseTriggerHandler.header('Customer email') + body)),
                CMS_Last_Customer_Reply__c = System.now(), CMS_Triage_Status__c = 'Pending');
            if (existing.Status == 'Resolved') u.Status = 'Reopened';
            else if (existing.Status == 'Waiting on Customer') u.Status = 'Working';
            update u;
            insert message(existing.Id, email, body);
            CMS_Triage.start(new List<Id>{ existing.Id });
            return existing.Id;
        }
        Case c = new Case(
            Origin = 'Email', Subject = email.subject == null ? '(no subject)' : email.subject.left(255),
            Description = body.left(32000), SuppliedEmail = email.fromAddress,
            SuppliedName = email.fromName == null ? null : email.fromName.left(80),
            CMS_Last_Customer_Reply__c = System.now()
        );
        if (existing != null) c.ParentId = existing.Id;    // follow-up to a closed case
        List<Contact> matches = [SELECT Id, AccountId FROM Contact WHERE Email = :email.fromAddress LIMIT 2];
        if (matches.size() == 1) { c.ContactId = matches[0].Id; c.AccountId = matches[0].AccountId; }
        Id general = CMS_Settings.queues().get('CMS_General');
        if (general != null) c.OwnerId = general;            // until triage routes it
        insert c;
        insert message(c.Id, email, body);
        return c.Id;
    }

    static Case taggedCase(String subject) {
        if (String.isBlank(subject)) return null;
        Matcher m = CASE_TAG.matcher(subject);
        if (!m.find()) return null;
        List<Case> found = [SELECT Id, Status, CMS_Thread_Text__c FROM Case WHERE CaseNumber = :m.group(1) LIMIT 1];
        return found.isEmpty() ? null : found[0];
    }

    static EmailMessage message(Id caseId, Messaging.InboundEmail email, String body) {
        return new EmailMessage(
            ParentId = caseId, Incoming = true, FromAddress = email.fromAddress,
            FromName = email.fromName == null ? null : email.fromName.left(1000),
            ToAddress = email.toAddresses == null ? null : String.join(email.toAddresses, ';').left(4000),
            Subject = email.subject == null ? null : email.subject.left(3000),
            TextBody = body.left(131072), Status = '0', MessageDate = System.now()
        );
    }

    /** Plain text of the email, without the quoted earlier messages. */
    @TestVisible
    static String bodyText(Messaging.InboundEmail email) {
        String t = email.plainTextBody;
        if (String.isBlank(t) && String.isNotBlank(email.htmlBody)) {
            t = email.htmlBody.replaceAll('(?i)<br\\s*/?>', '\n').replaceAll('(?i)</p>', '\n').stripHtmlTags();
        }
        if (t == null) return '';
        List<String> keep = new List<String>();
        for (String line : t.split('\n')) {
            String l = line.trim();
            if (l.startsWith('>')) continue;
            if (Pattern.matches('(?i)^On .{5,200} wrote:$', l) || l.startsWith('-----Original Message-----') || l.startsWith('From: ')) break;
            keep.add(line);
        }
        return String.join(keep, '\n').trim();
    }

    public static String append(String thread, String addition) {
        String t = String.isBlank(thread) ? addition : thread + '\n\n' + addition;
        return t.length() > 131072 ? t.right(131072) : t;
    }
}
