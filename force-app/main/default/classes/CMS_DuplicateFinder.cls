/**
 * Duplicate cases by plain scoring (no AI): same customer, same account reference, same category,
 * similar subject and text, within the look-back days. The agent confirms or dismisses the suggestion.
 */
public without sharing class CMS_DuplicateFinder {

    public class Match {
        @AuraEnabled public Id caseId;
        @AuraEnabled public String caseNumber;
        @AuraEnabled public String subject;
        @AuraEnabled public String status;
        @AuraEnabled public String category;
        @AuraEnabled public Datetime createdDate;
        @AuraEnabled public Integer score;
        @AuraEnabled public List<String> reasons = new List<String>();
    }

    static final Set<String> STOP = new Set<String>{
        'about', 'after', 'again', 'also', 'been', 'from', 'have', 'help', 'just', 'loan', 'need', 'please', 'that', 'thank',
        'thanks', 'their', 'there', 'they', 'this', 'what', 'when', 'will', 'with', 'would', 'your', 'account', 'hello', 'regards'
    };

    /** The best earlier matches for a case, highest score first. */
    public static List<Match> find(Case c, Integer max) {
        CMS_Setting__mdt s = CMS_Settings.get();
        Datetime since = (c.CreatedDate == null ? System.now() : c.CreatedDate).addDays(-CMS_Settings.num(s.Duplicate_Days__c, 14).intValue());
        Datetime until = c.CreatedDate == null ? System.now() : c.CreatedDate;
        List<String> ors = new List<String>();
        Map<String, Object> binds = new Map<String, Object>{ 'cid' => c.Id, 'since' => since, 'until' => until };
        if (c.ContactId != null) { ors.add('ContactId = :contactId'); binds.put('contactId', c.ContactId); }
        if (String.isNotBlank(c.SuppliedEmail)) { ors.add('SuppliedEmail = :email'); binds.put('email', c.SuppliedEmail); }
        if (String.isNotBlank(c.SuppliedPhone)) { ors.add('SuppliedPhone = :phone'); binds.put('phone', c.SuppliedPhone); }
        if (String.isNotBlank(c.CMS_Account_Reference__c)) { ors.add('CMS_Account_Reference__c = :ref'); binds.put('ref', c.CMS_Account_Reference__c); }
        if (ors.isEmpty()) return new List<Match>();       // no customer signal: never guess from the subject alone
        String soql = 'SELECT Id, CaseNumber, Subject, Status, CreatedDate, ContactId, SuppliedEmail, SuppliedPhone, '
            + 'CMS_Account_Reference__c, CMS_Category__c, CMS_Thread_Text__c, Description FROM Case '
            + 'WHERE Id != :cid AND CreatedDate >= :since AND CreatedDate <= :until '
            + 'AND (CMS_Duplicate_Status__c = null OR CMS_Duplicate_Status__c != \'Confirmed\') '
            + 'AND (' + String.join(ors, ' OR ') + ') ORDER BY CreatedDate DESC LIMIT 200';
        List<Match> out = new List<Match>();
        for (Case o : (List<Case>) Database.queryWithBinds(soql, binds, AccessLevel.SYSTEM_MODE)) {
            Match m = score(c, o);
            if (m.score > 0) out.add(m);
        }
        // sort by score, highest first
        for (Integer i = 0; i < out.size(); i++) {
            for (Integer j = i + 1; j < out.size(); j++) {
                if (out[j].score > out[i].score) { Match t = out[i]; out[i] = out[j]; out[j] = t; }
            }
        }
        while (out.size() > max) out.remove(out.size() - 1);
        return out;
    }

    @TestVisible
    static Match score(Case c, Case o) {
        Match m = new Match();
        m.caseId = o.Id; m.caseNumber = o.CaseNumber; m.subject = o.Subject; m.status = o.Status;
        m.category = o.CMS_Category__c; m.createdDate = o.CreatedDate;
        Integer s = 0;
        Boolean sameCustomer = (c.ContactId != null && c.ContactId == o.ContactId)
            || (String.isNotBlank(c.SuppliedEmail) && c.SuppliedEmail.equalsIgnoreCase(o.SuppliedEmail));
        if (sameCustomer) { s += 35; m.reasons.add('Same customer'); }
        if (String.isNotBlank(c.SuppliedPhone) && c.SuppliedPhone == o.SuppliedPhone) { s += 15; m.reasons.add('Same phone'); }
        if (String.isNotBlank(c.CMS_Account_Reference__c) && digits(c.CMS_Account_Reference__c) == digits(o.CMS_Account_Reference__c)
                && digits(c.CMS_Account_Reference__c).length() >= 4) {
            s += 30; m.reasons.add('Same account reference');
        }
        if (c.CMS_Category__c != null && c.CMS_Category__c == o.CMS_Category__c) { s += 15; m.reasons.add('Same category'); }
        Decimal sim = similarity(words(c.Subject + ' ' + (c.CMS_Thread_Text__c == null ? c.Description : c.CMS_Thread_Text__c)),
                                 words(o.Subject + ' ' + (o.CMS_Thread_Text__c == null ? o.Description : o.CMS_Thread_Text__c)));
        Integer simPoints = (sim * 40).round().intValue();
        if (simPoints >= 5) { s += Math.min(simPoints, 25); m.reasons.add('Similar wording (' + (sim * 100).round() + '%)'); }
        if (o.Status != 'Closed') { s += 5; m.reasons.add('Still open'); }
        m.score = Math.min(100, s);
        return m;
    }

    /** On triage: the newest case points to its best earlier match, if the score is high enough. */
    public static void suggest(Case merged, Case u) {
        if (merged.CMS_Duplicate_Status__c == 'Confirmed' || merged.CMS_Duplicate_Status__c == 'Not Duplicate') return;
        List<Match> top = find(merged, 1);
        Decimal threshold = CMS_Settings.num(CMS_Settings.get().Duplicate_Threshold__c, 60);
        if (!top.isEmpty() && top[0].score >= threshold) {
            u.CMS_Duplicate_Of__c = top[0].caseId;
            u.CMS_Duplicate_Score__c = top[0].score;
            u.CMS_Duplicate_Status__c = 'Suggested';
        }
    }

    static String digits(String s) {
        return s == null ? '' : s.replaceAll('[^0-9]', '');
    }

    @TestVisible
    static Set<String> words(String s) {
        Set<String> out = new Set<String>();
        if (s == null) return out;
        for (String w : s.toLowerCase().split('[^a-z0-9$]+')) {
            if (w.length() >= 4 && !STOP.contains(w)) out.add(w);
        }
        return out;
    }

    static Decimal similarity(Set<String> a, Set<String> b) {
        if (a.isEmpty() || b.isEmpty()) return 0;
        Set<String> inter = new Set<String>(a);
        inter.retainAll(b);
        Set<String> uni = new Set<String>(a);
        uni.addAll(b);
        return Decimal.valueOf(inter.size()) / uni.size();
    }
}
