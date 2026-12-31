import { LightningElement, api } from 'lwc';

export default class CmsCaseDetails extends LightningElement {
    @api recordId;

    customer = ['ContactId', 'AccountId', 'SuppliedName', 'SuppliedEmail', 'SuppliedPhone', 'CMS_Account_Reference__c', 'Origin', 'ParentId'];
    caseFields = ['Subject', 'Status', 'Priority', 'OwnerId', 'CMS_Category__c', 'CMS_Subcategory__c', 'IsEscalated', 'CreatedDate'];
    sla = ['CMS_First_Response_Due__c', 'CMS_First_Responded_On__c', 'CMS_Resolution_Due__c', 'CMS_SLA_Breached__c',
        'CMS_Last_Customer_Reply__c', 'CMS_Reopen_Count__c'];
    resolution = ['CMS_Resolution__c', 'CMS_Root_Cause__c', 'CMS_Resolved_On__c', 'CMS_Closure_Check__c', 'CMS_Closure_Notes__c',
        'CMS_Duplicate_Of__c', 'CMS_Duplicate_Status__c'];
    conversation = ['Description', 'CMS_Thread_Text__c'];
}
