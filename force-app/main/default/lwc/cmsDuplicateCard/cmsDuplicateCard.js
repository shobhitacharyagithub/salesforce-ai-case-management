import { LightningElement, api, wire } from 'lwc';
import { getRecord, notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import { NavigationMixin } from 'lightning/navigation';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getDuplicates from '@salesforce/apex/CMS_CaseController.getDuplicates';
import confirmDuplicate from '@salesforce/apex/CMS_CaseController.confirmDuplicate';
import notDuplicate from '@salesforce/apex/CMS_CaseController.notDuplicate';

export default class CmsDuplicateCard extends NavigationMixin(LightningElement) {
    @api recordId;
    view;
    busy = false;
    lastStamp;

    @wire(getRecord, { recordId: '$recordId', fields: ['Case.LastModifiedDate'] })
    watched({ data }) {
        if (data && data.fields.LastModifiedDate.value !== this.lastStamp) {
            this.lastStamp = data.fields.LastModifiedDate.value;
            this.load();
        }
    }

    async load() {
        try {
            this.view = await getDuplicates({ caseId: this.recordId });
        } catch (e) {
            this.view = undefined;
        }
    }

    get confirmed() { return this.view && this.view.status === 'Confirmed'; }
    get dismissed() { return this.view && this.view.status === 'Not Duplicate'; }
    get matches() {
        if (!this.view || !this.view.matches) return [];
        return this.view.matches.map((m) => ({
            ...m,
            reasonText: m.reasons.join(' · '),
            scoreClass: 'score ' + (m.score >= 60 ? 'score-high' : m.score >= 40 ? 'score-mid' : 'score-low'),
            suggested: this.view.status === 'Suggested' && this.view.duplicateOf === m.caseId,
            created: new Date(m.createdDate).toLocaleDateString()
        }));
    }
    get hasMatches() { return this.matches.length > 0; }
    get showActions() { return !this.confirmed; }

    open(e) {
        this[NavigationMixin.Navigate]({ type: 'standard__recordPage', attributes: { recordId: e.currentTarget.dataset.id, actionName: 'view' } });
    }

    async onConfirm(e) {
        const originalId = e.currentTarget.dataset.id;
        // eslint-disable-next-line no-alert
        if (!window.confirm('Close this case as a duplicate? Its conversation is copied to the other case.')) return;
        await this.act(() => confirmDuplicate({ caseId: this.recordId, originalId }), 'Closed as a duplicate');
    }

    async onDismiss() {
        await this.act(() => notDuplicate({ caseId: this.recordId }), 'Marked as not a duplicate');
    }

    async act(fn, ok) {
        this.busy = true;
        try {
            await fn();
            this.dispatchEvent(new ShowToastEvent({ title: ok, variant: 'success' }));
            notifyRecordUpdateAvailable([{ recordId: this.recordId }]);
            await this.load();
        } catch (e) {
            this.dispatchEvent(new ShowToastEvent({ title: 'Something went wrong', message: e.body ? e.body.message : e.message, variant: 'error' }));
        } finally {
            this.busy = false;
        }
    }
}
