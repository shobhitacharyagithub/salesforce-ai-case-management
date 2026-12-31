"""Generates the Case Management (CMS_) fields, objects, custom metadata, queues, Case statuses and permission set.

Run from the project folder:  python3 scripts/gen_metadata.py
Re-running overwrites the generated files (classes, LWC, pages, reports are hand-written or have their own script).
"""
import os
from xml.sax.saxutils import escape

ROOT = os.path.join(os.path.dirname(__file__), '..', 'force-app', 'main', 'default')
NS = 'http://soap.sforce.com/2006/04/metadata'
def _run_as():
    """Org username for queue members, the email service and the dashboard: CMS_RUN_AS, else the target org's user."""
    import json, subprocess
    if os.environ.get("CMS_RUN_AS"):
        return os.environ["CMS_RUN_AS"]
    out = subprocess.run(["sf", "org", "display", "-o", os.environ.get("CMS_ORG", "refi-dev"), "--json"],
                         capture_output=True, text=True).stdout
    return json.loads(out[out.index("{"):])["result"]["username"]


RUN_AS = _run_as()


def write(path, text):
    full = os.path.join(ROOT, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, 'w') as f:
        f.write(text)


def picklist(values, default=None):
    vals = ''.join(
        f'<value><fullName>{escape(v)}</fullName><default>{"true" if v == default else "false"}</default>'
        f'<label>{escape(v)}</label></value>' for v in values)
    return f'<valueSet><restricted>true</restricted><valueSetDefinition><sorted>false</sorted>{vals}</valueSetDefinition></valueSet>'


def field(obj, name, label, ftype, extra='', help_text=None, track=False):
    help_xml = f'<inlineHelpText>{escape(help_text)}</inlineHelpText>' if help_text else ''
    track_xml = '<trackHistory>true</trackHistory>' if track else ''
    write(f'objects/{obj}/fields/{name}.field-meta.xml',
          f'<?xml version="1.0" encoding="UTF-8"?>\n<CustomField xmlns="{NS}">\n'
          f'    <fullName>{name}</fullName>\n    <label>{escape(label)}</label>\n    <type>{ftype}</type>\n'
          f'    {extra}{help_xml}{track_xml}\n</CustomField>\n')


def text(obj, name, label, length=255, **kw):
    field(obj, name, label, 'Text', f'<length>{length}</length>', **kw)


def long_text(obj, name, label, length=32768, lines=3, **kw):
    field(obj, name, label, 'LongTextArea', f'<length>{length}</length><visibleLines>{lines}</visibleLines>', **kw)


def checkbox(obj, name, label, **kw):
    field(obj, name, label, 'Checkbox', '<defaultValue>false</defaultValue>', **kw)


def number(obj, name, label, precision=5, scale=0, **kw):
    field(obj, name, label, 'Number', f'<precision>{precision}</precision><scale>{scale}</scale>', **kw)


def lookup(obj, name, label, target, rel_name, rel_label, **kw):
    field(obj, name, label, 'Lookup',
          f'<referenceTo>{target}</referenceTo><relationshipName>{rel_name}</relationshipName>'
          f'<relationshipLabel>{escape(rel_label)}</relationshipLabel><deleteConstraint>SetNull</deleteConstraint>', **kw)


def formula(obj, name, label, ftype, expr, extra='', **kw):
    field(obj, name, label, ftype, f'<formula>{escape(expr)}</formula><formulaTreatBlanksAs>BlankAsZero</formulaTreatBlanksAs>{extra}', **kw)


def custom_object(name, label, plural, auto_format, desc, sharing, history=True):
    write(f'objects/{name}/{name}.object-meta.xml', f'''<?xml version="1.0" encoding="UTF-8"?>
<CustomObject xmlns="{NS}">
    <deploymentStatus>Deployed</deploymentStatus>
    <description>{escape(desc)}</description>
    <enableActivities>false</enableActivities>
    <enableHistory>{"true" if history else "false"}</enableHistory>
    <enableReports>true</enableReports>
    <enableSearch>true</enableSearch>
    <label>{escape(label)}</label>
    <nameField>
        <displayFormat>{auto_format}</displayFormat>
        <label>{escape(label)} Number</label>
        <startingNumber>1</startingNumber>
        <type>AutoNumber</type>
    </nameField>
    <pluralLabel>{escape(plural)}</pluralLabel>
    <sharingModel>{sharing}</sharingModel>
</CustomObject>
''')


# ---------------- Categories (also used for the picklist) ----------------
# (developer name, label, queue, default priority, first response hours, resolution hours, description for the AI)
CATEGORIES = [
    ('Payments_Autopay', 'Payments & Autopay', 'CMS_General', 'Medium', 24, 72,
     'Making or changing payments, autopay setup or failures, a payment not posted or posted late, payment amount questions, late fees caused by payment timing.'),
    ('Payoff_Lien_Release', 'Payoff & Lien Release', 'CMS_General', 'Medium', 24, 120,
     'Payoff quotes, paying the loan off, refunds of overpayment after payoff, title or lien release after payoff, release delays.'),
    ('Statements_Fees', 'Statements & Fees', 'CMS_General', 'Low', 48, 120,
     'Statement questions or missing statements, interest calculation, fee explanations or fee refund requests not caused by a payment-timing error.'),
    ('Escrow_Insurance', 'Escrow & Insurance', 'CMS_General', 'Medium', 48, 168,
     'Escrow analysis, tax or insurance payments from escrow, force-placed or lender-placed insurance, proof of insurance, GAP or warranty refunds.'),
    ('Credit_Reporting', 'Credit Reporting Dispute', 'CMS_Complaints', 'High', 24, 240,
     'The customer says what we report to credit bureaus is wrong (late payment marked, balance, account status) and asks for a correction.'),
    ('Hardship_Deferral', 'Hardship & Deferral', 'CMS_Hardship', 'High', 24, 120,
     'The customer cannot pay as agreed and asks for help: deferral, extension, forbearance, modification, due-date change because of money trouble.'),
    ('Collections', 'Collections', 'CMS_Hardship', 'High', 24, 120,
     'Past-due accounts, collection calls or letters, repossession or foreclosure notices and questions about them.'),
    ('Fraud_Identity', 'Fraud & Identity', 'CMS_Fraud', 'High', 4, 72,
     'Payments or a loan the customer did not make or open, identity theft, account takeover, suspicious contact pretending to be us, scams.'),
    ('Account_Access', 'Account Access', 'CMS_General', 'Medium', 24, 48,
     'Online banking or app login, password reset, locked account, updating contact details, paperless settings.'),
    ('General_Complaint', 'General Complaint', 'CMS_Complaints', 'High', 24, 360,
     'Dissatisfaction with our service or staff that fits no other category, for example rude treatment or repeated failures to call back.'),
    ('Other', 'Other', 'CMS_General', 'Low', 48, 168,
     'Anything that fits none of the above.'),
]
CATEGORY_LABELS = [c[1] for c in CATEGORIES]

QUEUES = [
    ('CMS_General', 'CMS General Servicing'),
    ('CMS_Complaints', 'CMS Complaints'),
    ('CMS_Hardship', 'CMS Hardship & Bereavement'),
    ('CMS_Fraud', 'CMS Fraud'),
]

ROOT_CAUSES = ['Bank Error', 'Customer Error', 'Process Gap', 'System Issue', 'Third Party', 'Policy',
               'No Fault Found', 'Duplicate', 'Other']

# ---------------- Case fields ----------------
C = 'Case'
field(C, 'CMS_Category__c', 'Category', 'Picklist', picklist(CATEGORY_LABELS), track=True,
      help_text='Set by AI triage; the agent can override it. Each category has a queue and SLA in CMS Category (custom metadata).')
text(C, 'CMS_Subcategory__c', 'Subcategory', 120)
field(C, 'CMS_AI_Priority__c', 'AI Priority', 'Picklist', picklist(['High', 'Medium', 'Low']),
      help_text='The priority the AI suggested. Priority (standard field) is what the team works to.')
field(C, 'CMS_Sentiment__c', 'Sentiment', 'Picklist', picklist(['Positive', 'Neutral', 'Negative', 'Angry']))
number(C, 'CMS_Escalation_Risk__c', 'Escalation Risk', 3, 0,
       help_text='0-100: how likely the customer is to escalate (complain to a regulator, threaten legal action, go to social media). At or above the threshold in CMS Setting the case is escalated.')
long_text(C, 'CMS_Escalation_Reason__c', 'Escalation Risk Reason', 32768, 2)
field(C, 'CMS_Triage_Status__c', 'Triage Status', 'Picklist', picklist(['Pending', 'Running', 'Done', 'Error'], default='Pending'))
field(C, 'CMS_Triaged_On__c', 'Triaged On', 'DateTime')
long_text(C, 'CMS_Triage_Error__c', 'Triage Error', 32768, 2)
long_text(C, 'CMS_Routing_Note__c', 'Routing Note', 32768, 2, help_text='Why the case went to its queue and got its priority (written by the routing rules).')
text(C, 'CMS_Account_Reference__c', 'Account Reference', 60, help_text='The loan or account number the customer gave, as written (AI).')
long_text(C, 'CMS_Customer_Asks__c', 'Customer Asks', 32768, 4,
          help_text='What the customer asked for, one per line (AI). The closure check makes sure each one was answered.')

FLAGS = [
    ('CMS_Complaint__c', 'Complaint', 'The customer expresses dissatisfaction about our product, service or staff and wants it put right. A complaint record is created for the register.'),
    ('CMS_Hardship__c', 'Financial Hardship', 'The customer says they cannot pay as agreed (job loss, illness, reduced income...).'),
    ('CMS_Bereavement__c', 'Bereavement', 'The case is about a customer or co-borrower who died, or the customer mentions a recent death that affects them.'),
    ('CMS_Fraud_Suspected__c', 'Fraud Suspected', 'Signs of fraud, identity theft or a scam.'),
    ('CMS_Opt_Out_Request__c', 'Opt-Out Request', 'The customer asks us, in any words, to stop texting, calling or contacting them. The Contact is opted out of SMS at once.'),
    ('CMS_Vulnerable__c', 'Vulnerable Customer', 'Signs the customer may need extra care: serious illness, disability, mental health, domestic abuse, age-related difficulty.'),
]
for name, label, help_text in FLAGS:
    checkbox(C, name, label, help_text=help_text)
long_text(C, 'CMS_Flag_Evidence__c', 'Flag Evidence', 32768, 3,
          help_text='For each flag: the AI answer, confidence, the customer quote and the reason (JSON). Shown in the AI Triage panel.')
formula(C, 'CMS_Primary_Flag__c', 'Primary Flag', 'Text',
        'IF(CMS_Fraud_Suspected__c, "Fraud", IF(CMS_Bereavement__c, "Bereavement", IF(CMS_Hardship__c, "Hardship", '
        'IF(CMS_Vulnerable__c, "Vulnerable", IF(CMS_Complaint__c, "Complaint", IF(CMS_Opt_Out_Request__c, "Opt-Out", "None"))))))',
        help_text='The most serious flag on the case, for reports.')

long_text(C, 'CMS_Summary__c', 'AI Summary', 32768, 4)
field(C, 'CMS_Summary_On__c', 'Summary On', 'DateTime')
text(C, 'CMS_Summary_Source__c', 'Summary Written By', 40)
long_text(C, 'CMS_Reply_Hint__c', 'Reply Hint', 32768, 2, help_text='What the agent wants the suggested reply to say (used by the reply prompt).')
long_text(C, 'CMS_Thread_Text__c', 'Conversation', 131072, 8,
          help_text='Everything the customer wrote and the call notes, oldest first, as plain text. The AI reads this.')

lookup(C, 'CMS_Duplicate_Of__c', 'Duplicate Of', 'Case', 'CMS_Duplicates', 'Possible Duplicates')
number(C, 'CMS_Duplicate_Score__c', 'Duplicate Score', 3, 0, help_text='0-100 from the duplicate rules (same customer, category, account reference, similar subject, recent).')
field(C, 'CMS_Duplicate_Status__c', 'Duplicate Status', 'Picklist', picklist(['Suggested', 'Confirmed', 'Not Duplicate']))

field(C, 'CMS_First_Response_Due__c', 'First Response Due', 'DateTime')
field(C, 'CMS_First_Responded_On__c', 'First Responded On', 'DateTime')
field(C, 'CMS_Resolution_Due__c', 'Resolution Due', 'DateTime')
formula(C, 'CMS_SLA_Breached__c', 'SLA Breached', 'Checkbox',
        'AND(NOT(IsClosed), NOT(ISPICKVAL(Status, "Resolved")), OR('
        'AND(ISBLANK(CMS_First_Responded_On__c), NOT(ISBLANK(CMS_First_Response_Due__c)), NOW() > CMS_First_Response_Due__c), '
        'AND(NOT(ISBLANK(CMS_Resolution_Due__c)), NOW() > CMS_Resolution_Due__c)))',
        help_text='First response or resolution is late.')
field(C, 'CMS_Last_Customer_Reply__c', 'Last Customer Reply', 'DateTime')
long_text(C, 'CMS_Resolution__c', 'Resolution', 32768, 3, track=False, help_text='What was done for the customer. Required to resolve.')
field(C, 'CMS_Root_Cause__c', 'Root Cause', 'Picklist', picklist(ROOT_CAUSES), track=True)
field(C, 'CMS_Resolved_On__c', 'Resolved On', 'DateTime')
field(C, 'CMS_Closure_Check__c', 'Closure Check', 'Picklist', picklist(['Not Run', 'Pass', 'Warnings']))
long_text(C, 'CMS_Closure_Notes__c', 'Closure Check Notes', 32768, 3)
number(C, 'CMS_Reopen_Count__c', 'Reopen Count', 3, 0)
case_fields_ro = {'CMS_Primary_Flag__c', 'CMS_SLA_Breached__c', 'CMS_Triaged_On__c', 'CMS_Triage_Error__c', 'CMS_Flag_Evidence__c',
                  'CMS_Summary_On__c', 'CMS_Summary_Source__c', 'CMS_Routing_Note__c', 'CMS_Reopen_Count__c', 'CMS_Resolved_On__c',
                  'CMS_Closure_Check__c', 'CMS_Closure_Notes__c', 'CMS_Last_Customer_Reply__c', 'CMS_Duplicate_Score__c'}

# ---------------- Contact fields (separate from the Refi SMS opt-out) ----------------
checkbox('Contact', 'CMS_SMS_Opt_Out__c', 'SMS Opt-Out (Cases)',
         help_text='Set when the customer asked us in a case to stop texting them. Do not send texts to this contact.')
field('Contact', 'CMS_Opt_Out_On__c', 'SMS Opt-Out On', 'DateTime')
text('Contact', 'CMS_Opt_Out_Source__c', 'SMS Opt-Out Source', 255)

# ---------------- AI decision log ----------------
D = 'CMS_AI_Decision__c'
custom_object(D, 'CMS AI Decision', 'CMS AI Decisions', 'AID-{00000}',
              'One answer from an AI (Claude or Prompt Builder) about a case, and what the agent did with it. Used for the audit trail, accuracy and cost.',
              'ControlledByParent', history=False)
field(D, 'Case__c', 'Case', 'MasterDetail',
      '<referenceTo>Case</referenceTo><relationshipName>CMS_AI_Decisions</relationshipName>'
      '<relationshipLabel>AI Decisions</relationshipLabel><relationshipOrder>0</relationshipOrder>'
      '<reparentableMasterDetail>false</reparentableMasterDetail><writeRequiresMasterRead>false</writeRequiresMasterRead>')
field(D, 'Job__c', 'Job', 'Picklist', picklist(['Triage', 'Summary', 'Reply', 'Closure Check']))
text(D, 'Item__c', 'Item', 80, help_text='What was decided, e.g. Category, Priority, Hardship flag.')
field(D, 'Provider__c', 'Provider', 'Picklist', picklist(['Claude', 'Prompt Builder']))
text(D, 'Model__c', 'Model', 80)
long_text(D, 'AI_Value__c', 'AI Value', 32768, 2)
long_text(D, 'Evidence__c', 'Evidence', 32768, 2, help_text='The customer quote and the reason the AI gave.')
field(D, 'Confidence__c', 'Confidence', 'Picklist', picklist(['High', 'Medium', 'Low']))
field(D, 'Agent_Action__c', 'Agent Action', 'Picklist', picklist(['Pending', 'Accepted', 'Overridden', 'Replaced'], default='Pending'),
      help_text='Pending: nobody has checked it. Accepted: the agent agreed. Overridden: the agent changed it. Replaced: a later AI run replaced it.')
long_text(D, 'Final_Value__c', 'Final Value', 32768, 2)
long_text(D, 'Override_Reason__c', 'Override Reason', 32768, 2)
lookup(D, 'Decided_By__c', 'Decided By', 'User', 'CMS_AI_Decisions_Decided', 'CMS AI Decisions Decided')
field(D, 'Decided_On__c', 'Decided On', 'DateTime')
field(D, 'Run_On__c', 'Run On', 'DateTime')
text(D, 'Run_Id__c', 'Run Id', 40, help_text='Rows written from the same AI call share this id.')
number(D, 'Input_Tokens__c', 'Input Tokens', 12, 0, help_text='On the first row of each Claude call only.')
number(D, 'Output_Tokens__c', 'Output Tokens', 12, 0)
number(D, 'Cost_USD__c', 'Cost (USD)', 10, 4, help_text='Claude tokens times the prices in CMS Setting (estimate). Prompt Builder uses Einstein credits and shows 0.')
formula(D, 'Overridden__c', 'Overridden', 'Number', 'IF(ISPICKVAL(Agent_Action__c, "Overridden"), 1, 0)', '<precision>1</precision><scale>0</scale>')
formula(D, 'Reviewed__c', 'Reviewed', 'Number', 'IF(OR(ISPICKVAL(Agent_Action__c, "Accepted"), ISPICKVAL(Agent_Action__c, "Overridden")), 1, 0)',
        '<precision>1</precision><scale>0</scale>')
field(C, 'CMS_AI_Cost_USD__c', 'AI Cost (USD)', 'Summary',
      '<summarizedField>CMS_AI_Decision__c.Cost_USD__c</summarizedField><summaryForeignKey>CMS_AI_Decision__c.Case__c</summaryForeignKey><summaryOperation>sum</summaryOperation>')
case_fields_ro.add('CMS_AI_Cost_USD__c')

# ---------------- Complaint register ----------------
K = 'CMS_Complaint__c'
custom_object(K, 'CMS Complaint', 'CMS Complaints', 'CMP-{00000}',
              'The complaints register: one record per case flagged as a complaint, with the acknowledgement and final response deadlines.',
              'ReadWrite')
lookup(K, 'Case__c', 'Case', 'Case', 'CMS_Complaints', 'Complaints')
lookup(K, 'Contact__c', 'Customer', 'Contact', 'CMS_Complaints', 'Complaints')
field(K, 'Status__c', 'Status', 'Picklist', picklist(['Open', 'Acknowledged', 'Final Response Sent', 'Closed'], default='Open'), track=True)
field(K, 'Received_On__c', 'Received On', 'Date')
field(K, 'Acknowledge_Due__c', 'Acknowledge By', 'Date')
field(K, 'Acknowledged_On__c', 'Acknowledged On', 'Date', track=True)
field(K, 'Final_Response_Due__c', 'Final Response Due', 'Date')
field(K, 'Final_Response_On__c', 'Final Response Sent On', 'Date', track=True)
field(K, 'Category__c', 'Category', 'Picklist', picklist(CATEGORY_LABELS))
long_text(K, 'Summary__c', 'What the Customer Complains About', 32768, 3)
field(K, 'Outcome__c', 'Outcome', 'Picklist', picklist(['Upheld', 'Partly Upheld', 'Not Upheld', 'Withdrawn']), track=True)
field(K, 'Redress_Amount__c', 'Redress Amount', 'Currency', '<precision>12</precision><scale>2</scale>', track=True)
field(K, 'Root_Cause__c', 'Root Cause', 'Picklist', picklist(ROOT_CAUSES))
checkbox(K, 'Regulator_Reportable__c', 'Regulator Reportable', help_text='Include in the complaints reported to the regulator.')
formula(K, 'Days_Open__c', 'Days Open', 'Number',
        'IF(ISBLANK(Final_Response_On__c), TODAY() - Received_On__c, Final_Response_On__c - Received_On__c)', '<precision>5</precision><scale>0</scale>')
formula(K, 'Overdue__c', 'Overdue', 'Checkbox',
        'OR(AND(ISBLANK(Acknowledged_On__c), TODAY() > Acknowledge_Due__c), AND(ISBLANK(Final_Response_On__c), TODAY() > Final_Response_Due__c))')

# ---------------- Custom metadata ----------------
def mdt_object(name, label, plural, desc):
    write(f'objects/{name}/{name}.object-meta.xml', f'''<?xml version="1.0" encoding="UTF-8"?>
<CustomObject xmlns="{NS}">
    <description>{escape(desc)}</description>
    <label>{escape(label)}</label>
    <pluralLabel>{escape(plural)}</pluralLabel>
    <visibility>Public</visibility>
</CustomObject>
''')


def mdt_field(obj, name, label, ftype, extra=''):
    write(f'objects/{obj}/fields/{name}.field-meta.xml',
          f'<?xml version="1.0" encoding="UTF-8"?>\n<CustomField xmlns="{NS}">\n    <fullName>{name}</fullName>\n'
          f'    <fieldManageability>DeveloperControlled</fieldManageability>\n    <label>{escape(label)}</label>\n'
          f'    <type>{ftype}</type>\n    {extra}\n</CustomField>\n')


def mdt_record(type_name, dev, label, values):
    vals = ''
    for k, v in values:
        if isinstance(v, bool):
            vals += f'    <values><field>{k}</field><value xsi:type="xsd:boolean">{"true" if v else "false"}</value></values>\n'
        elif isinstance(v, (int, float)):
            vals += f'    <values><field>{k}</field><value xsi:type="xsd:double">{v}</value></values>\n'
        else:
            vals += f'    <values><field>{k}</field><value xsi:type="xsd:string">{escape(v)}</value></values>\n'
    write(f'customMetadata/{type_name}.{dev}.md-meta.xml', f'''<?xml version="1.0" encoding="UTF-8"?>
<CustomMetadata xmlns="{NS}" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">
    <label>{escape(label)}</label>
    <protected>false</protected>
{vals}</CustomMetadata>
''')


M = 'CMS_Category__mdt'
mdt_object(M, 'CMS Category', 'CMS Categories', 'Case categories: queue, default priority, SLA hours, and the description the AI reads. The labels must match the Category picklist on Case.')
mdt_field(M, 'Queue__c', 'Queue (Developer Name)', 'Text', '<length>80</length>')
mdt_field(M, 'Default_Priority__c', 'Default Priority', 'Text', '<length>20</length>')
mdt_field(M, 'First_Response_Hours__c', 'First Response (Hours)', 'Number', '<precision>5</precision><scale>0</scale>')
mdt_field(M, 'Resolution_Hours__c', 'Resolution (Hours)', 'Number', '<precision>5</precision><scale>0</scale>')
mdt_field(M, 'Description__c', 'Description for the AI', 'LongTextArea', '<length>5000</length><visibleLines>3</visibleLines>')
mdt_field(M, 'Sort_Order__c', 'Sort Order', 'Number', '<precision>5</precision><scale>0</scale>')
for i, (dev, label, queue, prio, frh, rh, desc) in enumerate(CATEGORIES, start=1):
    mdt_record('CMS_Category', dev, label, [('Queue__c', queue), ('Default_Priority__c', prio), ('First_Response_Hours__c', frh),
                                           ('Resolution_Hours__c', rh), ('Description__c', desc), ('Sort_Order__c', i * 10)])

S = 'CMS_Setting__mdt'
mdt_object(S, 'CMS Setting', 'CMS Settings', 'Case Management settings. Record "Default" is used.')
SETTINGS = [
    ('Claude_Model__c', 'Claude Model', 'Text', '<length>80</length>', 'claude-sonnet-5-5'),
    ('Input_Price_Per_MTok__c', 'Input Price per Million Tokens (USD)', 'Number', '<precision>8</precision><scale>4</scale>', 2),
    ('Output_Price_Per_MTok__c', 'Output Price per Million Tokens (USD)', 'Number', '<precision>8</precision><scale>4</scale>', 10),
    ('Escalation_Threshold__c', 'Escalation Risk Threshold', 'Number', '<precision>3</precision><scale>0</scale>', 70),
    ('Duplicate_Threshold__c', 'Duplicate Score Threshold', 'Number', '<precision>3</precision><scale>0</scale>', 60),
    ('Duplicate_Days__c', 'Duplicate Look-Back (Days)', 'Number', '<precision>3</precision><scale>0</scale>', 14),
    ('Auto_Close_Days__c', 'Auto-Close After Resolved (Days)', 'Number', '<precision>3</precision><scale>0</scale>', 7),
    ('Complaint_Ack_Days__c', 'Complaint Acknowledge (Business Days)', 'Number', '<precision>3</precision><scale>0</scale>', 5),
    ('Complaint_Final_Days__c', 'Complaint Final Response (Business Days)', 'Number', '<precision>3</precision><scale>0</scale>', 15),
    ('Use_Prompt_Builder__c', 'Use Prompt Builder for Summary and Reply', 'Checkbox', '<defaultValue>true</defaultValue>', True),
    ('Summary_Template__c', 'Summary Prompt Template', 'Text', '<length>80</length>', 'CMS_Case_Summary'),
    ('Reply_Template__c', 'Reply Prompt Template', 'Text', '<length>80</length>', 'CMS_Suggested_Reply'),
]
for name, label, ftype, extra, _ in SETTINGS:
    mdt_field(S, name, label, ftype, extra)
mdt_record('CMS_Setting', 'Default', 'Default', [(n, v) for n, _, _, _, v in SETTINGS])

# ---------------- Queues ----------------
for dev, label in QUEUES:
    write(f'queues/{dev}.queue-meta.xml', f'''<?xml version="1.0" encoding="UTF-8"?>
<Queue xmlns="{NS}">
    <doesSendEmailToMembers>false</doesSendEmailToMembers>
    <name>{escape(label)}</name>
    <queueMembers>
        <users>
            <user>{RUN_AS}</user>
        </users>
    </queueMembers>
    <queueSobject>
        <sobjectType>Case</sobjectType>
    </queueSobject>
</Queue>
''')

# ---------------- Case statuses (keeps the org's existing New, Working, Escalated, Closed) ----------------
STATUSES = [('New', 'New', False, True), ('Triaged', 'Triaged', False, False), ('Working', 'In Progress', False, False),
            ('Waiting on Customer', 'Waiting on Customer', False, False), ('Escalated', 'Escalated', False, False),
            ('Resolved', 'Resolved', False, False), ('Reopened', 'Reopened', False, False), ('Closed', 'Closed', True, False)]
sv = ''.join(f'''    <standardValue>
        <fullName>{escape(n)}</fullName>
        <default>{"true" if d else "false"}</default>
        <label>{escape(l)}</label>
        <closed>{"true" if c else "false"}</closed>
    </standardValue>
''' for n, l, c, d in STATUSES)
write('standardValueSets/CaseStatus.standardValueSet-meta.xml', f'''<?xml version="1.0" encoding="UTF-8"?>
<StandardValueSet xmlns="{NS}">
    <sorted>false</sorted>
{sv}</StandardValueSet>
''')

# ---------------- Custom notification ----------------
write('notificationtypes/CMS_Case_Alert.notiftype-meta.xml', f'''<?xml version="1.0" encoding="UTF-8"?>
<CustomNotificationType xmlns="{NS}">
    <customNotifTypeName>CMS Case Alert</customNotifTypeName>
    <description>Fraud suspected, case escalated, or SLA breached.</description>
    <desktop>true</desktop>
    <masterLabel>CMS Case Alert</masterLabel>
    <mobile>true</mobile>
</CustomNotificationType>
''')

# ---------------- Permission set ----------------
def fp(obj, name, editable=True):
    return (f'    <fieldPermissions><editable>{"true" if editable else "false"}</editable>'
            f'<field>{obj}.{name}</field><readable>true</readable></fieldPermissions>\n')


def fields_of(obj):
    return sorted(f.split('.')[0] for f in os.listdir(os.path.join(ROOT, 'objects', obj, 'fields')))


fps = ''
for n in fields_of(C):
    fps += fp(C, n, n not in case_fields_ro)
for n in fields_of('Contact'):
    fps += fp('Contact', n)
for n in fields_of(D):
    if n != 'Case__c':
        fps += fp(D, n, n not in ('Overridden__c', 'Reviewed__c'))
for n in fields_of(K):
    fps += fp(K, n, n not in ('Days_Open__c', 'Overdue__c'))


def obj_perm(obj, create=True, edit=True, delete=False):
    b = lambda x: 'true' if x else 'false'
    return (f'    <objectPermissions><allowCreate>{b(create)}</allowCreate><allowDelete>{b(delete)}</allowDelete><allowEdit>{b(edit)}</allowEdit>'
            f'<allowRead>true</allowRead><modifyAllRecords>false</modifyAllRecords><object>{obj}</object>'
            f'<viewAllRecords>true</viewAllRecords></objectPermissions>\n')


CLASSES = ['CMS_CaseController', 'CMS_Claude', 'CMS_ClosureCheck', 'CMS_DuplicateFinder', 'CMS_EmailHandler', 'CMS_Generator',
           'CMS_Rules', 'CMS_Settings', 'CMS_Triage', 'CMS_CaseTriggerHandler']
write('permissionsets/CMS_Case_Agent.permissionset-meta.xml', f'''<?xml version="1.0" encoding="UTF-8"?>
<PermissionSet xmlns="{NS}">
    <applicationVisibilities><application>CMS_Service_Console</application><visible>true</visible></applicationVisibilities>
{''.join(f'    <classAccesses><apexClass>{c}</apexClass><enabled>true</enabled></classAccesses>{chr(10)}' for c in CLASSES)}    <customMetadataTypeAccesses><enabled>true</enabled><name>CMS_Category__mdt</name></customMetadataTypeAccesses>
    <customMetadataTypeAccesses><enabled>true</enabled><name>CMS_Setting__mdt</name></customMetadataTypeAccesses>
    <description>Work cases in the CMS Service Console: AI triage, routing, duplicates, suggested replies, closure check, complaints register.</description>
    <externalCredentialPrincipalAccesses><enabled>true</enabled><externalCredentialPrincipal>Claude-ClaudePrincipal</externalCredentialPrincipal></externalCredentialPrincipalAccesses>
{fps}    <hasActivationRequired>false</hasActivationRequired>
    <label>CMS Case Agent</label>
{obj_perm('Case')}{obj_perm('Contact', create=True, edit=True)}{obj_perm(D, create=False, edit=True)}{obj_perm(K)}    <tabSettings><tab>CMS_Complaint__c</tab><visibility>Visible</visibility></tabSettings>
    <tabSettings><tab>CMS_About</tab><visibility>Visible</visibility></tabSettings>
</PermissionSet>
''')

# ---------------- Tab for the complaints register ----------------
write('tabs/CMS_Complaint__c.tab-meta.xml', f'''<?xml version="1.0" encoding="UTF-8"?>
<CustomTab xmlns="{NS}">
    <customObject>true</customObject>
    <motif>Custom53:Bell</motif>
</CustomTab>
''')
print('generated')
