"""Generates the Case record page (CMS_Case_Record_Page), the console app (CMS_Service_Console)
and the About tab (CMS_About). Edit the text below, then run: python3 scripts/make_pages.py
"""
import os
from xml.sax.saxutils import escape

ROOT = os.path.join(os.path.dirname(__file__), '..', 'force-app', 'main', 'default')
NS = 'http://soap.sforce.com/2006/04/metadata'


def write(path, text):
    full = os.path.join(ROOT, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, 'w') as f:
        f.write(text)


def prop(name, value):
    return f'<componentInstanceProperties><name>{name}</name><value>{value}</value></componentInstanceProperties>'


def component(name, ident, props=''):
    return f'<itemInstances><componentInstance>{props}<componentName>{name}</componentName><identifier>{ident}</identifier></componentInstance></itemInstances>'


def related(rel, ident, rows='10'):
    return component('force:relatedListSingleContainer', ident,
                     prop('parentFieldApiName', 'Case.Id') + prop('relatedListApiName', rel) +
                     prop('relatedListComponentOverride', 'NONE') + prop('rowsToDisplay', rows))


# ---------------- Case record page ----------------
TABS = [
    ('work', 'Work', component('c:cmsReplyAssistant', 'c_cmsReplyAssistant')
     + related('EmailMessages', 'emails', '5')
     + component('runtime_sales_activities:activityPanel', 'activity')),
    ('details', 'Details', component('c:cmsCaseDetails', 'c_cmsCaseDetails')),
    ('ai', 'AI Decisions', related('CMS_AI_Decisions__r', 'aiDecisions', '20')),
    ('complaint', 'Complaint', related('CMS_Complaints__r', 'complaints', '5')),
    ('related', 'Related', related('Cases', 'childCases', '5') + related('CMS_Duplicates__r', 'duplicates', '5')
     + related('AttachedContentDocuments', 'files', '5')),
    ('history', 'History', related('Histories', 'history', '10')),
]
regions = []
for tab_id, _, body in TABS:
    regions.append(f'<flexiPageRegions>{body}<name>{tab_id}Facet</name><type>Facet</type></flexiPageRegions>')
tab_items = ''.join(
    component('flexipage:tab', f'{tab_id}Tab',
              (prop('active', 'true') if i == 0 else '') + prop('body', f'{tab_id}Facet') + prop('title', title))
    for i, (tab_id, title, _) in enumerate(TABS))
regions.append(f'<flexiPageRegions>{tab_items}<name>tabsFacet</name><type>Facet</type></flexiPageRegions>')

header = component('force:highlightsPanel', 'highlights', prop('collapsed', 'false') + prop('numVisibleActions', '3'))
main = component('c:cmsCaseActions', 'c_cmsCaseActions') + component('flexipage:tabset', 'tabset', prop('tabs', 'tabsFacet'))
sidebar = (component('c:cmsTriagePanel', 'c_cmsTriagePanel') + component('c:cmsCaseSummary', 'c_cmsCaseSummary')
           + component('c:cmsDuplicateCard', 'c_cmsDuplicateCard'))
write('flexipages/CMS_Case_Record_Page.flexipage-meta.xml',
      '<?xml version="1.0" encoding="UTF-8"?>\n<FlexiPage xmlns="http://soap.sforce.com/2006/04/metadata">'
      + ''.join(regions)
      + f'<flexiPageRegions>{header}<name>header</name><type>Region</type></flexiPageRegions>'
      + f'<flexiPageRegions>{main}<name>main</name><type>Region</type></flexiPageRegions>'
      + f'<flexiPageRegions>{sidebar}<name>sidebar</name><type>Region</type></flexiPageRegions>'
      + '<masterLabel>CMS Case Record Page</masterLabel><sobjectType>Case</sobjectType>'
      + '<template><name>flexipage:recordHomeTemplateDesktop</name></template><type>RecordPage</type></FlexiPage>\n')

# ---------------- Console app ----------------
APP_TABS = ['standard-Case', 'standard-Contact', 'standard-Account', 'CMS_Complaint__c', 'standard-report', 'standard-Dashboard', 'CMS_About']
write('applications/CMS_Service_Console.app-meta.xml', f'''<?xml version="1.0" encoding="UTF-8"?>
<CustomApplication xmlns="{NS}">
    <actionOverrides>
        <actionName>View</actionName>
        <content>CMS_Case_Record_Page</content>
        <formFactor>Large</formFactor>
        <skipRecordTypeSelect>false</skipRecordTypeSelect>
        <type>Flexipage</type>
        <pageOrSobjectType>Case</pageOrSobjectType>
    </actionOverrides>
    <brand>
        <headerColor>#0B5CAB</headerColor>
        <shouldOverrideOrgTheme>false</shouldOverrideOrgTheme>
    </brand>
    <description>AI case management for loan servicing: Claude triage and flags, rule-based routing and duplicates, Prompt Builder summaries and replies, closure check, complaints register.</description>
    <formFactors>Large</formFactors>
    <isNavAutoTempTabsDisabled>false</isNavAutoTempTabsDisabled>
    <isNavPersonalizationDisabled>false</isNavPersonalizationDisabled>
    <label>CMS Service Console</label>
    <navType>Console</navType>
{''.join(f'    <tabs>{t}</tabs>{chr(10)}' for t in APP_TABS)}    <uiType>Lightning</uiType>
    <workspaceConfig>
{''.join(f'        <mappings><tab>{t}</tab></mappings>{chr(10)}' for t in APP_TABS)}    </workspaceConfig>
</CustomApplication>
''')

# ---------------- About tab ----------------
S = []
S.append("""<h1><b>CMS Service Console: AI case management for loan servicing</b></h1>
<p>Customer cases (emails, phone calls) are read by <b>AI</b>, which suggests the category, priority and escalation risk, and flags complaints, financial hardship, bereavement, fraud, vulnerable customers and requests to stop contact, quoting the customer's own words. <b>Plain rules</b> (no AI) route the case, set the service levels, find duplicates and keep the complaints register.</p>
<p><b>People stay in charge.</b> The AI never sends anything, never closes a case and never removes a flag. Agents accept or change every AI value, with a reason, and each change is measured in the AI accuracy report.</p>""")
S.append("""<h2><b>The life of a case</b></h2>
<ol>
<li><b>Intake.</b> An email to the cases address (below) becomes a case. For a phone call, click <b>New</b> on the Cases tab, set Case Origin to Phone and write the call notes in Description. Use <b>Log a call</b> on an existing case.</li>
<li><b>AI triage</b> (Claude, 10 to 30 seconds). Category, priority, sentiment, escalation risk 0-100, what the customer asked for, the account reference, and six flags with the customer's words as evidence. Status becomes <b>Triaged</b>.</li>
<li><b>Routing</b> (rules). Fraud goes to <b>CMS Fraud</b>; bereavement, hardship and vulnerable customers to <b>CMS Hardship &amp; Bereavement</b>; complaints and high escalation risk to <b>CMS Complaints</b>; everything else by category (most to <b>CMS General Servicing</b>). Fraud, bereavement and high risk raise the priority to High. The <b>Routing</b> note on the panel says why.</li>
<li><b>Work.</b> Take the case from the queue (change the owner to yourself). Check the AI Triage panel, accept or change the values, read the summary, look at possible duplicates, draft a reply with the reply assistant, edit it and send it. Sending sets the status to <b>Waiting on Customer</b>.</li>
<li><b>Customer replies</b> by email come back to the same case (the subject carries <b>[Case #number]</b>). The status returns to <b>In Progress</b> and the AI reads the conversation again.</li>
<li><b>Resolve.</b> Click <b>Resolve</b>, write what was done and choose the root cause, then <b>Check before resolving</b>: the rules check the complaint record and the opt-out, and the AI checks that every customer ask was answered. You can resolve despite warnings; that is recorded.</li>
<li><b>Closure.</b> A resolved case closes by itself after 7 days without a customer reply. A reply within that time reopens it; a second reopen escalates it. A reply to a closed case opens a new follow-up case.</li>
</ol>""")
S.append("""<h2><b>The flags</b></h2>
<table border="1" cellpadding="6">
<tr><th>Flag</th><th>What it means</th><th>What happens</th></tr>
<tr><td><b>Complaint</b></td><td>The customer is dissatisfied and wants it put right.</td><td>A record is added to the <b>CMS Complaints</b> register with the acknowledge-by date (5 business days) and final response date (15 business days). The case goes to the Complaints queue.</td></tr>
<tr><td><b>Financial hardship</b></td><td>The customer cannot pay as agreed.</td><td>Hardship &amp; Bereavement queue.</td></tr>
<tr><td><b>Bereavement</b></td><td>A borrower or close family member has died.</td><td>Hardship &amp; Bereavement queue, priority High. The reply starts with condolences.</td></tr>
<tr><td><b>Fraud suspected</b></td><td>Payments or loans the customer did not make, identity theft, scams.</td><td>Fraud queue, priority High, 4-hour first response, bell alert to the queue.</td></tr>
<tr><td><b>Asked us to stop contact</b></td><td>"Stop texting me", "quit calling" and similar, in any words.</td><td>The Contact is opted out of SMS at once (<b>SMS Opt-Out (Cases)</b>), as the FCC rule lets consumers revoke consent by any reasonable means. A keyword rule backs up the AI. A person can reverse it on the Contact.</td></tr>
<tr><td><b>Vulnerable customer</b></td><td>Serious illness, disability, abuse, age-related difficulty and similar.</td><td>Hardship &amp; Bereavement queue.</td></tr>
</table>
<p>The AI can add a flag but never removes one. To remove a flag, click <b>Change</b> on it and give a reason.</p>""")
S.append("""<h2><b>Which AI does what</b></h2>
<table border="1" cellpadding="6">
<tr><th>Job</th><th>AI</th><th>Why</th></tr>
<tr><td>Triage and flags</td><td>Claude (Anthropic), through the org's Claude Named Credential</td><td>Structured answers with the customer's exact words as evidence; good at subtle hardship and bereavement wording. About one US cent per case.</td></tr>
<tr><td>Case summary and suggested reply</td><td>Einstein Prompt Builder (templates CMS Case Summary and CMS Suggested Reply)</td><td>The text stays in Salesforce (Einstein Trust Layer). If Prompt Builder fails, Claude writes it instead and the screen says so.</td></tr>
<tr><td>Closure check</td><td>Claude</td><td>Compares every customer ask with the conversation and the resolution.</td></tr>
<tr><td>Duplicates, routing, service levels</td><td>No AI: plain rules</td><td>Structured checks are faster, free and predictable.</td></tr>
</table>""")
S.append("""<h2><b>Measuring the AI</b></h2>
<ul>
<li>Every AI answer is saved as an <b>AI Decision</b> on the case (tab AI Decisions): the AI value, its evidence, and what the agent did: <b>Accepted</b>, <b>Overridden</b> (with the reason) or Pending.</li>
<li><b>Accept all</b> on the triage panel accepts every value you have not changed. Please click it once you have checked the panel: it is how accuracy is measured.</li>
<li>A sent reply counts as Accepted when sent unchanged, Overridden when edited.</li>
<li>Reports in the <b>CMS Reports</b> folder and the <b>CMS Service</b> dashboard: open cases by category and priority, SLA breaches, flagged cases, AI accuracy by item, AI cost by month, and the complaints register.</li>
</ul>""")
S.append("""<h2><b>Cases by email</b></h2>
<p>Send customer emails to:</p>
<p><b>CASES_ADDRESS</b></p>
<p>The sender is matched to a Contact by email address when exactly one Contact has it. Attachments are not kept in this version.</p>""")
S.append("""<h2><b>Settings (administrators)</b></h2>
<ul>
<li><b>CMS Category</b> (custom metadata): each category's queue, default priority, first response and resolution hours, and the description the AI reads. A new category also needs a new value in the Case field Category.</li>
<li><b>CMS Setting</b> record Default: Claude model and prices, escalation risk threshold (70), duplicate score threshold (60) and look-back days (14), auto-close days (7), complaint acknowledge and final response business days (5 and 15), and whether Prompt Builder is used.</li>
<li>The deadlines are placeholders for a demo, not legal advice: set them to the rules that apply to your business.</li>
<li>The hourly job <b>CMS hourly</b> escalates cases past their service level and closes resolved cases.</li>
</ul>""")

about_path = os.path.join(os.path.dirname(__file__), 'cases_address.txt')
address = open(about_path).read().strip() if os.path.exists(about_path) else '(run scripts/make_pages.py after the email service is deployed)'
S = [s.replace('CASES_ADDRESS', escape(address)) for s in S]

items = ''
for n, html in enumerate(S):
    items += component('flexipage:richText', f'cmsAbout{n}', prop('richTextValue', escape(html, {'"': '&quot;'})))
write('flexipages/CMS_About.flexipage-meta.xml', f'''<?xml version="1.0" encoding="UTF-8"?>
<FlexiPage xmlns="{NS}">
    <flexiPageRegions>{items}<name>main</name><type>Region</type></flexiPageRegions>
    <masterLabel>About CMS Service Console</masterLabel>
    <template><name>flexipage:defaultAppHomeTemplate</name></template>
    <type>AppPage</type>
</FlexiPage>
''')
write('tabs/CMS_About.tab-meta.xml', f'''<?xml version="1.0" encoding="UTF-8"?>
<CustomTab xmlns="{NS}">
    <description>How to use the CMS Service Console.</description>
    <flexiPage>CMS_About</flexiPage>
    <label>About Cases</label>
    <motif>Custom55:Book</motif>
</CustomTab>
''')
print('ok')
