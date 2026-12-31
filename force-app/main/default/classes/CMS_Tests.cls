@IsTest
private class CMS_Tests {

    /** Answers like Claude: triage, closure check or text, depending on the system prompt. */
    class ClaudeMock implements HttpCalloutMock {
        Integer status = 200;
        String triage;
        ClaudeMock() {}
        ClaudeMock(Integer status) { this.status = status; }
        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(status);
            if (status != 200) { res.setBody('{"error":"boom"}'); return res; }
            Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(req.getBody());
            String sys = (String) body.get('system');
            String answer;
            if (sys.contains('You triage')) answer = triage == null ? triageJson() : triage;
            else if (sys.contains('ready to be resolved')) answer = closureJson();
            else answer = '{"text":"Dear Pat, thank you for your message. Kind regards,\\n[Agent name]"}';
            res.setBody(JSON.serialize(new Map<String, Object>{
                'model' => 'claude-sonnet-5-5', 'stop_reason' => 'end_turn',
                'usage' => new Map<String, Object>{ 'input_tokens' => 1000, 'output_tokens' => 200 },
                'content' => new List<Object>{ new Map<String, Object>{ 'type' => 'text', 'text' => answer } }
            }));
            return res;
        }
    }

    static String flag(Boolean value, String quote) {
        return '{"value":' + value + ',"confidence":"High","quote":"' + quote + '","reason":"test"}';
    }

    static String triageJson() {
        return '{"category":"Payments & Autopay","subcategory":"Late posting","priority":"Medium",'
        + '"priority_reason":"fee dispute","sentiment":"Angry","escalation_risk":80,"escalation_reason":"mentions the CFPB",'
        + '"account_reference":"AL-12345678","customer_asks":["Refund the $25 late fee","Fix the posting date"],'
        + '"flags":{"complaint":' + flag(true, 'This is unacceptable') + ',"hardship":' + flag(false, '')
        + ',"bereavement":' + flag(false, '') + ',"fraud":' + flag(false, '') + ',"opt_out":' + flag(true, 'stop texting me')
        + ',"vulnerable":' + flag(false, '') + '},"one_line":"Late fee after a payment posted late."}';
    }

    static String closureJson() {
        return '{"asks":{"ask_1":{"answered":true,"note":"refund confirmed"},'
        + '"ask_2":{"answered":false,"note":"not mentioned"}},"warnings":["No apology given."],"summary":"Mostly ready."}';
    }

    static Contact contact() {
        Contact c = new Contact(FirstName = 'Pat', LastName = 'Example', Email = 'pat.example@example.com');
        insert c;
        return c;
    }

    static Case newCase(Id contactId, String text) {
        return new Case(Subject = 'Late fee on my auto loan', Description = text, Origin = 'Web', ContactId = contactId,
                        SuppliedEmail = 'pat.example@example.com');
    }

    @IsTest
    static void triageRoutesFlagsAndLogs() {
        Contact ct = contact();
        Test.setMock(HttpCalloutMock.class, new ClaudeMock());
        Test.startTest();
        Case c = newCase(ct.Id, 'I paid on the 3rd, you posted it on the 6th. This is unacceptable. Please stop texting me.');
        insert c;
        Test.stopTest();

        c = [SELECT Status, Priority, OwnerId, IsEscalated, CMS_Category__c, CMS_Triage_Status__c, CMS_Complaint__c, CMS_Opt_Out_Request__c,
                    CMS_Escalation_Risk__c, CMS_Customer_Asks__c, CMS_Routing_Note__c, CMS_Account_Reference__c, CMS_AI_Cost_USD__c,
                    CMS_First_Response_Due__c
             FROM Case WHERE Id = :c.Id];
        System.assertEquals('Done', c.CMS_Triage_Status__c);
        System.assertEquals('Payments & Autopay', c.CMS_Category__c);
        System.assertEquals('High', c.Priority, 'risk 80 >= 70 raises the priority');
        System.assertEquals(true, c.IsEscalated);
        System.assertEquals('Escalated', c.Status);
        System.assertEquals(CMS_Settings.queues().get('CMS_Complaints'), c.OwnerId);
        System.assert(c.CMS_Complaint__c);
        System.assert(c.CMS_Opt_Out_Request__c);
        System.assertEquals('AL-12345678', c.CMS_Account_Reference__c);
        System.assert(c.CMS_Customer_Asks__c.contains('Refund'));
        System.assertNotEquals(null, c.CMS_First_Response_Due__c);
        System.assert(c.CMS_AI_Cost_USD__c > 0);
        System.assertEquals(10, [SELECT COUNT() FROM CMS_AI_Decision__c WHERE Case__c = :c.Id AND Job__c = 'Triage']);
        System.assertEquals(1, [SELECT COUNT() FROM CMS_Complaint__c WHERE Case__c = :c.Id]);
        System.assert([SELECT CMS_SMS_Opt_Out__c FROM Contact WHERE Id = :ct.Id].CMS_SMS_Opt_Out__c);

        CMS_CaseController.TriageView v = CMS_CaseController.getTriage(c.Id);
        System.assertEquals(10, v.pending);
        System.assertEquals(6, v.flags.size());
        System.assertEquals(4, v.items.size());
        v = CMS_CaseController.acceptAll(c.Id);
        System.assertEquals(0, v.pending);
    }

    @IsTest
    static void aiNeverClearsAFlagAndKeepsOverrides() {
        Contact ct = contact();
        CMS_CaseTriggerHandler.skipTriage = true;
        Case c = newCase(ct.Id, 'My husband passed away last month.');
        c.CMS_Bereavement__c = true;
        insert c;
        CMS_CaseTriggerHandler.skipTriage = false;
        Test.setMock(HttpCalloutMock.class, new ClaudeMock());
        Test.startTest();
        CMS_Triage.run(c.Id);
        Test.stopTest();
        c = [SELECT CMS_Bereavement__c, OwnerId, Priority FROM Case WHERE Id = :c.Id];
        System.assert(c.CMS_Bereavement__c, 'the AI said no bereavement but must not clear the flag');
        System.assertEquals(CMS_Settings.queues().get('CMS_Hardship'), c.OwnerId);
        System.assertEquals('High', c.Priority);
    }

    @IsTest
    static void overrideReroutesAndRecordsReason() {
        Contact ct = contact();
        Test.setMock(HttpCalloutMock.class, new ClaudeMock());
        Test.startTest();
        Case c = newCase(ct.Id, 'Someone made a payment from an account I do not own.');
        insert c;
        Test.stopTest();
        CMS_CaseController.overrideItem(c.Id, 'Fraud flag', 'Yes', 'Customer describes an unknown payment');
        c = [SELECT OwnerId, CMS_Fraud_Suspected__c FROM Case WHERE Id = :c.Id];
        System.assert(c.CMS_Fraud_Suspected__c);
        System.assertEquals(CMS_Settings.queues().get('CMS_Fraud'), c.OwnerId);
        CMS_AI_Decision__c d = [SELECT Agent_Action__c, Final_Value__c, Override_Reason__c FROM CMS_AI_Decision__c
                                WHERE Case__c = :c.Id AND Item__c = 'Fraud flag'];
        System.assertEquals('Overridden', d.Agent_Action__c);
        System.assertEquals('Yes', d.Final_Value__c);
        CMS_CaseController.overrideItem(c.Id, 'Category', 'Fraud & Identity', 'Wrong category');
        CMS_CaseController.overrideItem(c.Id, 'Priority', 'Low', 'test');
        CMS_CaseController.overrideItem(c.Id, 'Escalation risk', '10', 'calm customer');
        try {
            CMS_CaseController.overrideItem(c.Id, 'Sentiment', 'Neutral', '');
            System.assert(false, 'a reason is required');
        } catch (AuraHandledException e) {
            System.assert(true);
        }
    }

    @IsTest
    static void triageErrorIsShownOnTheCase() {
        Test.setMock(HttpCalloutMock.class, new ClaudeMock(500));
        Test.startTest();
        Case c = newCase(null, 'Hello');
        insert c;
        Test.stopTest();
        c = [SELECT CMS_Triage_Status__c, CMS_Triage_Error__c FROM Case WHERE Id = :c.Id];
        System.assertEquals('Error', c.CMS_Triage_Status__c);
        System.assert(c.CMS_Triage_Error__c.contains('500'));
    }

    @IsTest
    static void keywordOptOutWithoutAi() {
        System.assert(CMS_Rules.keywordOptOut('Please stop texting me about this.'));
        System.assert(CMS_Rules.keywordOptOut('do not call me again'));
        System.assert(!CMS_Rules.keywordOptOut('When is my next payment due?'));
        CMS_CaseTriggerHandler.skipTriage = true;
        Case c = newCase(null, 'Quit calling my work number.');
        insert c;
        System.assert([SELECT CMS_Opt_Out_Request__c FROM Case WHERE Id = :c.Id].CMS_Opt_Out_Request__c);
    }

    @IsTest
    static void duplicatesScoreSameCustomer() {
        Contact ct = contact();
        CMS_CaseTriggerHandler.skipTriage = true;
        Case first = newCase(ct.Id, 'Late fee charged although I paid on time, loan AL-12345678');
        first.CMS_Category__c = 'Payments & Autopay';
        first.CMS_Account_Reference__c = 'AL-12345678';
        insert first;
        Case second = newCase(ct.Id, 'Second email: late fee charged although I paid on time');
        second.CMS_Category__c = 'Payments & Autopay';
        second.CMS_Account_Reference__c = 'AL 12345678';
        insert second;
        Case loaded = [SELECT Id, CreatedDate, ContactId, SuppliedEmail, SuppliedPhone, Subject, Description, CMS_Thread_Text__c,
                              CMS_Account_Reference__c, CMS_Category__c, CMS_Duplicate_Status__c FROM Case WHERE Id = :second.Id];
        List<CMS_DuplicateFinder.Match> m = CMS_DuplicateFinder.find(loaded, 3);
        System.assertEquals(1, m.size());
        System.assertEquals(first.Id, m[0].caseId);
        System.assert(m[0].score >= 60, 'score ' + m[0].score);
        Case u = new Case(Id = second.Id);
        CMS_DuplicateFinder.suggest(loaded, u);
        System.assertEquals(first.Id, u.CMS_Duplicate_Of__c);

        CMS_CaseController.DuplicateView v = CMS_CaseController.getDuplicates(second.Id);
        System.assertEquals(1, v.matches.size());
        CMS_CaseController.notDuplicate(second.Id);
        CMS_CaseController.confirmDuplicate(second.Id, first.Id);
        second = [SELECT Status, ParentId, CMS_Duplicate_Status__c FROM Case WHERE Id = :second.Id];
        System.assertEquals('Closed', second.Status);
        System.assertEquals(first.Id, second.ParentId);
        System.assert([SELECT CMS_Thread_Text__c FROM Case WHERE Id = :first.Id].CMS_Thread_Text__c.contains('Merged from duplicate'));
        // no customer signal -> no matches
        System.assertEquals(0, CMS_DuplicateFinder.find(new Case(Subject = 'x'), 3).size());
    }

    @IsTest
    static void summaryReplyPromptBuilderAndFallback() {
        Contact ct = contact();
        CMS_CaseTriggerHandler.skipTriage = true;
        Case c = newCase(ct.Id, 'Please refund the fee.');
        insert c;
        Test.setMock(HttpCalloutMock.class, new ClaudeMock());
        Test.startTest();
        CMS_Generator.promptBuilderFails = true;          // callout first: Claude writes the draft
        CMS_CaseController.Draft d = CMS_CaseController.draftReply(c.Id);
        System.assertEquals('Claude', d.provider);
        System.assert(d.note.contains('Prompt Builder failed'));
        System.assertEquals('pat.example@example.com', d.toAddress);
        System.assert(d.subject.contains('[Case #'));
        CMS_Generator.promptBuilderFails = false;
        CMS_Generator.promptBuilderAnswer = 'The customer wants a fee refund.';
        CMS_Generator.Output s = CMS_CaseController.refreshSummary(c.Id);
        System.assertEquals('Prompt Builder', s.provider);
        CMS_CaseController.saveHint(c.Id, 'We refunded the fee.');
        CMS_CaseController.sendReply(c.Id, d.text + ' Edited.', d.decisionId);
        Test.stopTest();
        c = [SELECT Status, CMS_Summary__c, CMS_First_Responded_On__c, CMS_Thread_Text__c FROM Case WHERE Id = :c.Id];
        System.assertEquals('Waiting on Customer', c.Status);
        System.assertNotEquals(null, c.CMS_First_Responded_On__c);
        System.assertEquals('The customer wants a fee refund.', c.CMS_Summary__c);
        System.assert(c.CMS_Thread_Text__c.contains('Agent reply'));
        System.assertEquals('Overridden', [SELECT Agent_Action__c FROM CMS_AI_Decision__c WHERE Id = :d.decisionId].Agent_Action__c);
        System.assertEquals(1, [SELECT COUNT() FROM EmailMessage WHERE ParentId = :c.Id AND Incoming = false]);
    }

    @IsTest
    static void closureCheckResolveReopenClose() {
        Contact ct = contact();
        CMS_CaseTriggerHandler.skipTriage = true;
        Case c = newCase(ct.Id, 'Refund my fee and fix the date.');
        c.CMS_Customer_Asks__c = 'Refund the $25 late fee\nFix the posting date';
        c.CMS_Complaint__c = true;
        insert c;
        Test.setMock(HttpCalloutMock.class, new ClaudeMock());
        Test.startTest();
        CMS_ClosureCheck.Result blocked = CMS_CaseController.runClosureCheck(c.Id, '', null);
        System.assertEquals(2, blocked.blockers.size());
        CMS_ClosureCheck.Result r = CMS_CaseController.runClosureCheck(c.Id, 'Refunded the fee.', 'Bank Error');
        Test.stopTest();
        System.assert(r.aiRan);
        System.assertEquals(2, r.asks.size());
        System.assert(r.warnings.size() >= 3, String.valueOf(r.warnings));    // not answered, no apology, complaint final response...
        CMS_CaseController.resolve(c.Id, 'Refunded the fee.', 'Bank Error', JSON.serialize(r));
        c = [SELECT Status, CMS_Closure_Check__c, CMS_Resolved_On__c FROM Case WHERE Id = :c.Id];
        System.assertEquals('Resolved', c.Status);
        System.assertEquals('Warnings', c.CMS_Closure_Check__c);
        System.assertEquals('Overridden', [SELECT Agent_Action__c FROM CMS_AI_Decision__c WHERE Case__c = :c.Id AND Job__c = 'Closure Check'].Agent_Action__c);

        CMS_CaseController.reopen(c.Id);
        System.assertEquals(1, [SELECT CMS_Reopen_Count__c FROM Case WHERE Id = :c.Id].CMS_Reopen_Count__c);
        update new Case(Id = c.Id, Status = 'Resolved');
        CMS_CaseController.reopen(c.Id);
        Case again = [SELECT Status, IsEscalated, CMS_Reopen_Count__c FROM Case WHERE Id = :c.Id];
        System.assertEquals(2, again.CMS_Reopen_Count__c);
        System.assert(again.IsEscalated, 'second reopen escalates');

        Case open = newCase(null, 'x');
        insert open;
        try {
            update new Case(Id = open.Id, Status = 'Closed');
            System.assert(false, 'closing needs resolution and root cause');
        } catch (DmlException e) {
            System.assert(e.getMessage().contains('Resolution'));
        }
        try {
            CMS_CaseController.setStatus(open.Id, 'Resolved');
            System.assert(false);
        } catch (AuraHandledException e) {
            System.assert(true);
        }
    }

    @IsTest
    static void emailIntakeNewReplyAndFollowUp() {
        Contact ct = contact();
        Test.setMock(HttpCalloutMock.class, new ClaudeMock());
        Messaging.InboundEmail email = new Messaging.InboundEmail();
        email.fromAddress = 'pat.example@example.com';
        email.fromName = 'Pat Example';
        email.subject = 'Late fee';
        email.plainTextBody = 'I was charged a late fee.\n\nOn Mon, Dec 14, 2026 at 9:00 AM Bank wrote:\n> old text';
        email.toAddresses = new List<String>{ 'cases@example.com' };
        Test.startTest();
        Messaging.InboundEmailResult res = new CMS_EmailHandler().handleInboundEmail(email, new Messaging.InboundEnvelope());
        Test.stopTest();
        System.assert(res.success);
        Case c = [SELECT Id, CaseNumber, ContactId, Origin, Description, Status FROM Case WHERE SuppliedEmail = 'pat.example@example.com'];
        System.assertEquals(ct.Id, c.ContactId);
        System.assertEquals('Email', c.Origin);
        System.assert(!c.Description.contains('old text'));
        System.assertEquals(1, [SELECT COUNT() FROM EmailMessage WHERE ParentId = :c.Id AND Incoming = true]);

        update new Case(Id = c.Id, Status = 'Resolved', CMS_Resolution__c = 'Done', CMS_Root_Cause__c = 'Policy');
        email.subject = 'Re: Late fee [Case #' + c.CaseNumber + ']';
        email.plainTextBody = 'The fee is still there.';
        CMS_EmailHandler.receive(email);
        Case r = [SELECT Status, CMS_Thread_Text__c FROM Case WHERE Id = :c.Id];
        System.assertEquals('Reopened', r.Status);
        System.assert(r.CMS_Thread_Text__c.contains('still there'));

        update new Case(Id = c.Id, Status = 'Closed');
        Id followUp = CMS_EmailHandler.receive(email);
        System.assertNotEquals(c.Id, followUp);
        System.assertEquals(c.Id, [SELECT ParentId FROM Case WHERE Id = :followUp].ParentId);
    }

    @IsTest
    static void callNotesEscalationAndScheduler() {
        Contact ct = contact();
        CMS_CaseTriggerHandler.skipTriage = true;
        Case c = newCase(ct.Id, 'Question about my statement.');
        insert c;
        Test.setMock(HttpCalloutMock.class, new ClaudeMock());
        Test.startTest();
        CMS_CaseController.logCall(c.Id, 'Customer called, asked about the fee.', 'Inbound');
        CMS_CaseController.escalate(c.Id, 'Customer asked for a manager');
        Test.stopTest();
        System.assertEquals(1, [SELECT COUNT() FROM Task WHERE WhatId = :c.Id]);
        c = [SELECT Status, IsEscalated, CMS_Thread_Text__c FROM Case WHERE Id = :c.Id];
        System.assert(c.IsEscalated);
        System.assert(c.CMS_Thread_Text__c.contains('Inbound call notes'));

        Case late = newCase(null, 'late');
        insert late;
        update new Case(Id = late.Id, CMS_First_Response_Due__c = System.now().addHours(-1));
        Case done = newCase(null, 'done');
        insert done;
        update new Case(Id = done.Id, Status = 'Resolved', CMS_Resolution__c = 'Answered', CMS_Root_Cause__c = 'Policy');
        update new Case(Id = done.Id, CMS_Resolved_On__c = System.now().addDays(-8));
        CMS_Scheduler.runNow();
        System.assert([SELECT IsEscalated FROM Case WHERE Id = :late.Id].IsEscalated);
        System.assertEquals('Closed', [SELECT Status FROM Case WHERE Id = :done.Id].Status);
        System.schedule('CMS test', '0 0 * * * ?', new CMS_Scheduler());
    }

    @IsTest
    static void helpers() {
        System.assertEquals(Date.newInstance(2026, 12, 21), CMS_Settings.addBusinessDays(Date.newInstance(2026, 12, 14), 5));
        System.assertEquals('Other', CMS_Settings.category('Not a category').DeveloperName);
        System.assertEquals(4, CMS_Settings.queues().size());
        System.assertNotEquals(null, CMS_Triage.schema());
        try {
            CMS_Claude.parse('{"stop_reason":"refusal","content":[]}');
            System.assert(false);
        } catch (CMS_Claude.ClaudeException e) {
            System.assert(e.getMessage().contains('declined'));
        }
    }
}
