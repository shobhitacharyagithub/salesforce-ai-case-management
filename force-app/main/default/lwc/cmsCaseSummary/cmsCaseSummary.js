import { LightningElement, api, wire } from 'lwc';
import { getRecord, getFieldValue, notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import refreshSummary from '@salesforce/apex/CMS_CaseController.refreshSummary';
import SUMMARY from '@salesforce/schema/Case.CMS_Summary__c';
import SUMMARY_ON from '@salesforce/schema/Case.CMS_Summary_On__c';
import SOURCE from '@salesforce/schema/Case.CMS_Summary_Source__c';

export default class CmsCaseSummary extends LightningElement {
    @api recordId;
    busy = false;
    note;

    @wire(getRecord, { recordId: '$recordId', fields: [SUMMARY, SUMMARY_ON, SOURCE] })
    record;

    get summary() { return getFieldValue(this.record.data, SUMMARY); }
    get meta() {
        const on = getFieldValue(this.record.data, SUMMARY_ON);
        if (!on) return '';
        return 'Written by ' + getFieldValue(this.record.data, SOURCE) + ' on ' + new Date(on).toLocaleString();
    }
    get buttonLabel() { return this.summary ? 'Refresh' : 'Summarize'; }

    async onRefresh() {
        this.busy = true;
        this.note = undefined;
        try {
            const out = await refreshSummary({ caseId: this.recordId });
            this.note = out.note;
            notifyRecordUpdateAvailable([{ recordId: this.recordId }]);
        } catch (e) {
            this.dispatchEvent(new ShowToastEvent({ title: 'The summary could not be written', message: e.body ? e.body.message : e.message, variant: 'error' }));
        } finally {
            this.busy = false;
        }
    }
}
