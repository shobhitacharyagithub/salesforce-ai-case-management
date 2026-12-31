/**
 * Settings, categories, queues and date helpers for Case Management.
 */
public with sharing class CMS_Settings {

    static CMS_Setting__mdt cached;
    static List<CMS_Category__mdt> cachedCategories;
    static Map<String, Id> cachedQueues;

    public static CMS_Setting__mdt get() {
        if (cached == null) cached = CMS_Setting__mdt.getInstance('Default');
        return cached;
    }

    public static Decimal num(Decimal value, Decimal fallback) {
        return value == null ? fallback : value;
    }

    public static List<CMS_Category__mdt> categories() {
        if (cachedCategories == null) {
            cachedCategories = [
                SELECT DeveloperName, MasterLabel, Queue__c, Default_Priority__c, First_Response_Hours__c,
                       Resolution_Hours__c, Description__c, Sort_Order__c
                FROM CMS_Category__mdt ORDER BY Sort_Order__c
            ];
        }
        return cachedCategories;
    }

    public static List<String> categoryLabels() {
        List<String> out = new List<String>();
        for (CMS_Category__mdt c : categories()) out.add(c.MasterLabel);
        return out;
    }

    /** The category with this label, or "Other". */
    public static CMS_Category__mdt category(String label) {
        CMS_Category__mdt other;
        for (CMS_Category__mdt c : categories()) {
            if (c.MasterLabel == label) return c;
            if (c.DeveloperName == 'Other') other = c;
        }
        return other;
    }

    /** Queue developer name -> queue id, for the CMS queues. */
    public static Map<String, Id> queues() {
        if (cachedQueues == null) {
            cachedQueues = new Map<String, Id>();
            for (Group g : [SELECT Id, DeveloperName FROM Group WHERE Type = 'Queue' AND DeveloperName LIKE 'CMS_%']) {
                cachedQueues.put(g.DeveloperName, g.Id);
            }
        }
        return cachedQueues;
    }

    public static String queueLabel(String developerName) {
        Map<String, String> labels = new Map<String, String>{
            'CMS_General' => 'General Servicing', 'CMS_Complaints' => 'Complaints',
            'CMS_Hardship' => 'Hardship & Bereavement', 'CMS_Fraud' => 'Fraud'
        };
        return labels.containsKey(developerName) ? labels.get(developerName) : developerName;
    }

    static Id businessHoursId;

    /** Adds hours using the org's default business hours (24x7 in this org). */
    public static Datetime addHours(Datetime start, Decimal hours) {
        if (start == null || hours == null) return null;
        if (businessHoursId == null) businessHoursId = [SELECT Id FROM BusinessHours WHERE IsDefault = true LIMIT 1].Id;
        return BusinessHours.add(businessHoursId, start, (Long) (hours * 3600000));
    }

    /** Adds working days (Monday to Friday). Public holidays are not counted. */
    public static Date addBusinessDays(Date start, Integer days) {
        Date d = start;
        Integer added = 0;
        while (added < days) {
            d = d.addDays(1);
            Integer dow = Math.mod(Date.newInstance(1900, 1, 7).daysBetween(d), 7);   // 0 = Sunday
            if (dow != 0 && dow != 6) added++;
        }
        return d;
    }
}
