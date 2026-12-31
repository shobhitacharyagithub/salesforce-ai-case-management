import { LightningElement, api } from 'lwc';
import { notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import saveHint from '@salesforce/apex/CMS_CaseController.saveHint';
import draftReply from '@salesforce/apex/CMS_CaseController.draftReply';
import sendReply from '@salesforce/apex/CMS_CaseController.sendReply';

export default class CmsReplyAssistant extends LightningElement {
    @api recordId;
    hint = '';
    draft;
    text = '';
    busy = false;
    busyText = '';

    get hasDraft() { return !!this.draft; }
    get canSend() { return this.hasDraft && this.draft.toAddress && this.text && !this.busy; }
    get cannotSend() { return !this.canSend; }
    get sourceText() {
        if (!this.draft) return '';
        return 'Drafted by ' + this.draft.provider + '. Check every fact before sending.';
    }
    get draftLabel() { return this.hasDraft ? 'Draft again' : 'Draft a reply'; }

    onHint(e) { this.hint = e.detail.value; }
    onText(e) { this.text = e.detail.value; }

    async onDraft() {
        this.busy = true;
        this.busyText = 'The AI is writing a draft...';
        try {
            await saveHint({ caseId: this.recordId, replyHint: this.hint });     // the prompt reads the hint from the case
            this.draft = await draftReply({ caseId: this.recordId });
            this.text = this.draft.text;
        } catch (e) {
            this.toast('The draft could not be written', this.message(e), 'error');
        } finally {
            this.busy = false;
        }
    }

    async onCopy() {
        try {
            await navigator.clipboard.writeText(this.text);
            this.toast('Copied', '', 'success');
        } catch (e) {
            this.toast('Copy failed', 'Select the text and copy it by hand.', 'warning');
        }
    }

    async onSend() {
        // eslint-disable-next-line no-alert
        if (!window.confirm('Send this email to ' + this.draft.toAddress + '?')) return;
        this.busy = true;
        this.busyText = 'Sending...';
        try {
            await sendReply({ caseId: this.recordId, body: this.text, decisionId: this.draft.decisionId });
            this.toast('Reply sent', 'The case is now Waiting on Customer.', 'success');
            this.draft = undefined;
            this.text = '';
            this.hint = '';
            notifyRecordUpdateAvailable([{ recordId: this.recordId }]);
        } catch (e) {
            this.toast('Not sent', this.message(e), 'error');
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
