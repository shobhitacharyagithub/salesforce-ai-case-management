import { LightningElement, api, wire } from 'lwc';
import { getRecord, notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getTriage from '@salesforce/apex/CMS_CaseController.getTriage';
import acceptAll from '@salesforce/apex/CMS_CaseController.acceptAll';
import overrideItem from '@salesforce/apex/CMS_CaseController.overrideItem';
import rerunTriage from '@salesforce/apex/CMS_CaseController.rerunTriage';

const WATCH = ['Case.LastModifiedDate', 'Case.CMS_Triage_Status__c'];
const OPTIONS = {
    Priority: ['High', 'Medium', 'Low'],
    Sentiment: ['Positive', 'Neutral', 'Negative', 'Angry'],
    Flag: ['Yes', 'No']
};

export default class CmsTriagePanel extends LightningElement {
    @api recordId;
    view;
    error;
    busy = false;
    editing;          // item being changed
    newValue;
    reason;
    pollTimer;
    pollCount = 0;
    lastStamp;

    @wire(getRecord, { recordId: '$recordId', fields: WATCH })
    watched({ data }) {
        if (!data) return;
        const stamp = data.fields.LastModifiedDate.value + data.fields.CMS_Triage_Status__c.value;
        if (stamp !== this.lastStamp) {
            this.lastStamp = stamp;
            this.load();
        }
    }

    disconnectedCallback() {
        clearTimeout(this.pollTimer);
    }

    async load() {
        try {
            this.view = await getTriage({ caseId: this.recordId });
            this.error = undefined;
            this.schedulePoll();
        } catch (e) {
            this.error = this.message(e);
        }
    }

    schedulePoll() {
        clearTimeout(this.pollTimer);
        if (this.running && this.pollCount < 60) {
            this.pollCount++;
            // eslint-disable-next-line @lwc/lwc/no-async-operation
            this.pollTimer = setTimeout(async () => {
                const before = this.view?.record?.CMS_Triage_Status__c;
                await this.load();
                if (before !== this.view?.record?.CMS_Triage_Status__c) {
                    notifyRecordUpdateAvailable([{ recordId: this.recordId }]);
                }
            }, 4000);
        } else if (!this.running) {
            this.pollCount = 0;
        }
    }

    get rec() { return this.view ? this.view.record : {}; }
    get running() { return this.rec.CMS_Triage_Status__c === 'Pending' || this.rec.CMS_Triage_Status__c === 'Running'; }
    get failed() { return this.rec.CMS_Triage_Status__c === 'Error'; }
    get done() { return this.rec.CMS_Triage_Status__c === 'Done'; }
    get hasPending() { return this.view && this.view.pending > 0; }
    get acceptLabel() { return 'Accept all (' + (this.view ? this.view.pending : 0) + ')'; }
    get risk() { return this.rec.CMS_Escalation_Risk__c || 0; }
    get riskHigh() { return this.view && this.risk >= this.view.threshold; }
    get riskClass() { return 'risk-bar ' + (this.riskHigh ? 'risk-high' : this.risk >= 40 ? 'risk-mid' : 'risk-low'); }
    get riskStyle() { return 'width:' + this.risk + '%'; }
    get slaText() {
        if (this.rec.CMS_SLA_Breached__c) return 'SLA breached';
        if (!this.rec.CMS_First_Responded_On__c && this.rec.CMS_First_Response_Due__c) return 'First reply due ' + this.fmt(this.rec.CMS_First_Response_Due__c);
        if (this.rec.CMS_Resolution_Due__c) return 'Resolve by ' + this.fmt(this.rec.CMS_Resolution_Due__c);
        return '';
    }
    get slaClass() { return this.rec.CMS_SLA_Breached__c ? 'badge badge-red' : 'badge'; }
    get costText() { return this.view && this.view.aiCost ? 'AI cost on this case: $' + Number(this.view.aiCost).toFixed(4) : ''; }

    get items() {
        if (!this.view) return [];
        const values = {
            Category: (this.rec.CMS_Category__c || '') + (this.rec.CMS_Subcategory__c ? ' / ' + this.rec.CMS_Subcategory__c : ''),
            Priority: this.rec.Priority + (this.rec.CMS_AI_Priority__c && this.rec.CMS_AI_Priority__c !== this.rec.Priority ? ' (AI said ' + this.rec.CMS_AI_Priority__c + ')' : ''),
            Sentiment: this.rec.CMS_Sentiment__c,
            'Escalation risk': this.risk + ' / 100'
        };
        return this.view.items.map((i) => ({
            ...i,
            shown: values[i.item],
            isRisk: i.item === 'Escalation risk',
            chip: this.chip(i.action),
            editing: this.editing === i.item
        }));
    }

    get flags() {
        if (!this.view) return [];
        return this.view.flags.map((f) => ({
            ...f,
            icon: f.value ? 'utility:warning' : 'utility:dash',
            rowClass: 'flag ' + (f.value ? 'flag-on' : 'flag-off'),
            chip: this.chip(f.action),
            editing: this.editing === f.item,
            showQuote: f.value && f.quote,
            showReason: f.value && f.reason
        }));
    }

    get activeFlags() { return this.flags.filter((f) => f.value); }
    get otherFlags() { return this.flags.filter((f) => !f.value); }
    get editingOther() { return this.otherFlags.find((f) => f.editing); }
    get otherFlagText() { return this.otherFlags.map((f) => f.label).join(', '); }

    get editOptions() {
        let list;
        if (this.editing === 'Category') list = this.view.categories;
        else if (OPTIONS[this.editing]) list = OPTIONS[this.editing];
        else if (this.editing && this.editing.endsWith('flag')) list = OPTIONS.Flag;
        return (list || []).map((v) => ({ label: v, value: v }));
    }
    get editIsNumber() { return this.editing === 'Escalation risk'; }

    chip(action) {
        if (!action) return null;
        const cls = { Pending: 'chip chip-pending', Accepted: 'chip chip-ok', Overridden: 'chip chip-changed' }[action] || 'chip';
        return { label: action === 'Pending' ? 'Not checked' : action, cls };
    }

    fmt(v) {
        return new Date(v).toLocaleString(undefined, { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
    }

    startEdit(e) {
        this.editing = e.currentTarget.dataset.item;
        const flag = this.view.flags.find((f) => f.item === this.editing);
        if (flag) this.newValue = flag.value ? 'No' : 'Yes';
        else if (this.editing === 'Category') this.newValue = this.rec.CMS_Category__c;
        else if (this.editing === 'Priority') this.newValue = this.rec.Priority;
        else if (this.editing === 'Sentiment') this.newValue = this.rec.CMS_Sentiment__c;
        else this.newValue = String(this.risk);
        this.reason = '';
    }
    cancelEdit() { this.editing = undefined; }
    onValue(e) { this.newValue = e.detail.value; }
    onReason(e) { this.reason = e.detail.value; }

    async saveEdit() {
        if (!this.reason) {
            this.toast('Give a reason', 'A short reason helps measure how accurate the AI is.', 'warning');
            return;
        }
        await this.act(() => overrideItem({ caseId: this.recordId, item: this.editing, value: this.newValue, reason: this.reason }), 'Saved');
        this.editing = undefined;
    }

    async onAcceptAll() {
        await this.act(() => acceptAll({ caseId: this.recordId }), 'AI values accepted');
    }

    async onRerun() {
        this.pollCount = 0;
        await this.act(() => rerunTriage({ caseId: this.recordId }).then(() => getTriage({ caseId: this.recordId })), 'Triage started');
    }

    async act(fn, okText) {
        this.busy = true;
        try {
            const result = await fn();
            if (result && result.record) this.view = result;
            this.toast(okText, '', 'success');
            notifyRecordUpdateAvailable([{ recordId: this.recordId }]);
            this.schedulePoll();
        } catch (e) {
            this.toast('Something went wrong', this.message(e), 'error');
        } finally {
            this.busy = false;
        }
    }

    toast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }

    message(e) {
        return (e && e.body && e.body.message) || (e && e.message) || 'Unknown error';
    }
}
