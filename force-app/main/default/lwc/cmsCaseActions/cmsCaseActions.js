import { LightningElement, api, wire } from 'lwc';
import { getRecord, getFieldValue, notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import logCall from '@salesforce/apex/CMS_CaseController.logCall';
import escalate from '@salesforce/apex/CMS_CaseController.escalate';
import reopen from '@salesforce/apex/CMS_CaseController.reopen';
import setStatus from '@salesforce/apex/CMS_CaseController.setStatus';
import runClosureCheck from '@salesforce/apex/CMS_CaseController.runClosureCheck';
import resolve from '@salesforce/apex/CMS_CaseController.resolve';
import STATUS from '@salesforce/schema/Case.Status';
import RESOLUTION from '@salesforce/schema/Case.CMS_Resolution__c';
import ROOT from '@salesforce/schema/Case.CMS_Root_Cause__c';
import CASE_NUMBER from '@salesforce/schema/Case.CaseNumber';

const ROOT_CAUSES = ['Bank Error', 'Customer Error', 'Process Gap', 'System Issue', 'Third Party', 'Policy', 'No Fault Found', 'Other'];
const STAGES = ['New', 'Triaged', 'Working', 'Waiting on Customer', 'Resolved', 'Closed'];
const STAGE_LABELS = { Working: 'In Progress' };

export default class CmsCaseActions extends LightningElement {
    @api recordId;
    panel;            // 'call' | 'escalate' | 'resolve'
    busy = false;
    notes = '';
    direction = 'Inbound';
    reason = '';
    resolution = '';
    rootCause;
    check;

    @wire(getRecord, { recordId: '$recordId', fields: [STATUS, RESOLUTION, ROOT, CASE_NUMBER] })
    record;

    get status() { return getFieldValue(this.record.data, STATUS); }
    get isOpen() { return this.status !== 'Resolved' && this.status !== 'Closed'; }
    get isDone() { return !this.isOpen; }
    get stages() {
        const s = this.status === 'Escalated' || this.status === 'Reopened' ? 'Working' : this.status;
        const at = STAGES.indexOf(s);
        return STAGES.map((st, i) => ({
            key: st,
            label: STAGE_LABELS[st] || st,
            cls: 'stage ' + (i < at ? 'stage-done' : i === at ? 'stage-current' : '')
        }));
    }
    get statusNote() {
        if (this.status === 'Escalated') return 'Escalated';
        if (this.status === 'Reopened') return 'Reopened by the customer';
        return '';
    }
    get showCall() { return this.panel === 'call'; }
    get showEscalate() { return this.panel === 'escalate'; }
    get showResolve() { return this.panel === 'resolve'; }
    get directionOptions() { return [{ label: 'Customer called us', value: 'Inbound' }, { label: 'We called the customer', value: 'Outbound' }]; }
    get rootOptions() { return ROOT_CAUSES.map((v) => ({ label: v, value: v })); }
    get canResolve() { return this.check && this.check.blockers.length === 0 && !this.busy; }
    get cannotResolve() { return !this.canResolve; }
    get resolveLabel() { return this.check && this.check.warnings.length ? 'Resolve anyway' : 'Resolve'; }
    get checkAsks() {
        return (this.check ? this.check.asks : []).map((a, i) => ({
            key: 'a' + i, ...a, icon: a.answered ? 'utility:success' : 'utility:close', variant: a.answered ? 'success' : 'error'
        }));
    }
    get hasBlockers() { return this.check && this.check.blockers.length > 0; }
    get hasWarnings() { return this.check && this.check.warnings.length > 0; }
    get checkPassed() { return this.check && !this.hasBlockers && !this.hasWarnings; }

    open(e) {
        this.panel = this.panel === e.currentTarget.dataset.panel ? undefined : e.currentTarget.dataset.panel;
        this.check = undefined;
        if (this.panel === 'resolve') {
            this.resolution = getFieldValue(this.record.data, RESOLUTION) || '';
            this.rootCause = getFieldValue(this.record.data, ROOT);
        }
    }
    close() { this.panel = undefined; }
    onNotes(e) { this.notes = e.detail.value; }
    onDirection(e) { this.direction = e.detail.value; }
    onReason(e) { this.reason = e.detail.value; }
    onResolution(e) { this.resolution = e.detail.value; this.check = undefined; }
    onRoot(e) { this.rootCause = e.detail.value; this.check = undefined; }

    async saveCall() {
        await this.act(() => logCall({ caseId: this.recordId, notes: this.notes, direction: this.direction }),
            'Call notes saved. The AI is reading them again.');
        this.notes = '';
    }

    async saveEscalate() {
        await this.act(() => escalate({ caseId: this.recordId, reason: this.reason }), 'Case escalated');
        this.reason = '';
    }

    async waiting() { await this.act(() => setStatus({ caseId: this.recordId, status: 'Waiting on Customer' }), 'Waiting on Customer'); }
    async working() { await this.act(() => setStatus({ caseId: this.recordId, status: 'Working' }), 'In Progress'); }
    async onReopen() { await this.act(() => reopen({ caseId: this.recordId }), 'Case reopened'); }

    async runCheck() {
        this.busy = true;
        try {
            this.check = await runClosureCheck({ caseId: this.recordId, resolution: this.resolution, rootCause: this.rootCause });
        } catch (e) {
            this.toast('The check could not run', this.message(e), 'error');
        } finally {
            this.busy = false;
        }
    }

    async doResolve() {
        await this.act(() => resolve({ caseId: this.recordId, resolution: this.resolution, rootCause: this.rootCause,
            checkJson: JSON.stringify(this.check) }), 'Case resolved');
        this.check = undefined;
    }

    async act(fn, ok) {
        this.busy = true;
        try {
            await fn();
            this.toast(ok, '', 'success');
            this.panel = undefined;
            notifyRecordUpdateAvailable([{ recordId: this.recordId }]);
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
