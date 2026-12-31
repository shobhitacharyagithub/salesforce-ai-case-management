"""Generates the CMS report types, reports (folder CMS Reports) and the CMS Service dashboard.
Run: python3 scripts/make_reports.py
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


CASE_FIELDS = ['CaseNumber', 'Subject', 'Status', 'Priority', 'Origin', 'CreatedDate', 'ClosedDate', 'IsClosed', 'IsEscalated',
               'CMS_Category__c', 'CMS_Subcategory__c', 'CMS_AI_Priority__c', 'CMS_Sentiment__c', 'CMS_Escalation_Risk__c',
               'CMS_Triage_Status__c', 'CMS_Primary_Flag__c', 'CMS_Complaint__c', 'CMS_Hardship__c', 'CMS_Bereavement__c',
               'CMS_Fraud_Suspected__c', 'CMS_Opt_Out_Request__c', 'CMS_Vulnerable__c', 'CMS_SLA_Breached__c',
               'CMS_First_Response_Due__c', 'CMS_First_Responded_On__c', 'CMS_Resolution_Due__c', 'CMS_Reopen_Count__c',
               'CMS_Root_Cause__c', 'CMS_Closure_Check__c', 'CMS_Duplicate_Status__c', 'CMS_AI_Cost_USD__c']
AI_FIELDS = ['Name', 'Job__c', 'Item__c', 'Provider__c', 'Model__c', 'AI_Value__c', 'Confidence__c', 'Agent_Action__c', 'Final_Value__c',
             'Override_Reason__c', 'Run_On__c', 'Input_Tokens__c', 'Output_Tokens__c', 'Cost_USD__c', 'Overridden__c', 'Reviewed__c']
K_FIELDS = ['Name', 'Status__c', 'Received_On__c', 'Acknowledge_Due__c', 'Acknowledged_On__c', 'Final_Response_Due__c',
            'Final_Response_On__c', 'Category__c', 'Outcome__c', 'Redress_Amount__c', 'Root_Cause__c', 'Regulator_Reportable__c',
            'Days_Open__c', 'Overdue__c', 'Case__c', 'Contact__c']


def cols(fields, table):
    return ''.join(f'        <columns><checkedByDefault>false</checkedByDefault><field>{f}</field><table>{table}</table></columns>\n' for f in fields)


def report_type(dev, label, desc, base, sections, join=None):
    j = f'    <join><outerJoin>false</outerJoin><relationship>{join}</relationship></join>\n' if join else ''
    secs = ''.join(f'    <sections>\n{c}        <masterLabel>{escape(m)}</masterLabel>\n    </sections>\n' for m, c in sections)
    write(f'reportTypes/{dev}.reportType-meta.xml', f'''<?xml version="1.0" encoding="UTF-8"?>
<ReportType xmlns="{NS}">
    <baseObject>{base}</baseObject>
    <category>cases</category>
    <deployed>true</deployed>
    <description>{escape(desc)}</description>
{j}    <label>{escape(label)}</label>
{secs}</ReportType>
''')


report_type('CMS_Cases', 'CMS Cases', 'Cases with the AI triage, flags and service-level fields', 'Case',
            [('Case', cols(CASE_FIELDS, 'Case'))])
report_type('CMS_Cases_AI', 'CMS Cases with AI Decisions', 'Every AI answer on a case and what the agent did with it', 'Case',
            [('Case', cols(['CaseNumber', 'Subject', 'Status', 'CMS_Category__c'], 'Case')),
             ('AI Decisions', cols(AI_FIELDS, 'Case.CMS_AI_Decisions__r'))], join='CMS_AI_Decisions__r')
report_type('CMS_Complaints', 'CMS Complaints', 'The complaints register', 'CMS_Complaint__c',
            [('Complaint', cols(K_FIELDS, 'CMS_Complaint__c'))])

write('reports/CMS_Reports.reportFolder-meta.xml', f'''<?xml version="1.0" encoding="UTF-8"?>
<ReportFolder xmlns="{NS}">
    <accessType>Public</accessType>
    <name>CMS Reports</name>
    <publicFolderAccess>ReadWrite</publicFolderAccess>
</ReportFolder>
''')


def report(dev, name, desc, rtype, prefix, columns, groups, filters=(), date_col=None, sums=()):
    c = ''.join(f'    <columns>{"<aggregateTypes>Sum</aggregateTypes>" if f in sums else ""}<field>{prefix}{f}</field></columns>\n' for f in columns)
    g = ''
    for f in groups:
        gran = '<dateGranularity>Month</dateGranularity>' if f.endswith('Run_On__c') else '<dateGranularity>Day</dateGranularity>'
        g += f'    <groupingsDown>{gran}<field>{prefix}{f}</field><sortOrder>Asc</sortOrder></groupingsDown>\n'
    flt = ''
    if filters:
        items = ''.join(f'<criteriaItems><column>{prefix}{f}</column><columnToColumn>false</columnToColumn><isUnlocked>true</isUnlocked>'
                        f'<operator>{op}</operator><value>{escape(v)}</value></criteriaItems>' for f, op, v in filters)
        flt = f'    <filter>{items}</filter>\n'
    write(f'reports/CMS_Reports/{dev}.report-meta.xml', f'''<?xml version="1.0" encoding="UTF-8"?>
<Report xmlns="{NS}">
{c}    <description>{escape(desc)}</description>
{flt}    <format>Summary</format>
{g}    <name>{escape(name)}</name>
    <params><name>co</name><value>1</value></params>
    <reportType>{rtype}__c</reportType>
    <scope>organization</scope>
    <showDetails>true</showDetails>
    <showGrandTotal>true</showGrandTotal>
    <showSubTotals>true</showSubTotals>
    <timeFrameFilter><dateColumn>{prefix}{date_col or "CreatedDate"}</dateColumn><interval>INTERVAL_CUSTOM</interval></timeFrameFilter>
</Report>
''')


P = 'Case$'
report('CMS_Open_By_Category', 'Open Cases by Category', 'Open cases by category and priority', 'CMS_Cases', P,
       ['CaseNumber', 'Subject', 'Status', 'CMS_Primary_Flag__c', 'CMS_Escalation_Risk__c', 'CreatedDate'],
       ['CMS_Category__c', 'Priority'], [('IsClosed', 'equals', 'False')])
report('CMS_SLA_Breached', 'SLA Breached Cases', 'Open cases past their first response or resolution time', 'CMS_Cases', P,
       ['CaseNumber', 'Subject', 'Status', 'Priority', 'CMS_First_Response_Due__c', 'CMS_Resolution_Due__c'],
       ['CMS_Category__c'], [('IsClosed', 'equals', 'False'), ('CMS_SLA_Breached__c', 'equals', 'True')])
report('CMS_Flagged_Cases', 'Flagged Cases', 'Cases with a complaint, hardship, bereavement, fraud, vulnerable or opt-out flag', 'CMS_Cases', P,
       ['CaseNumber', 'Subject', 'Status', 'CMS_Category__c', 'CMS_Complaint__c', 'CMS_Hardship__c', 'CMS_Bereavement__c',
        'CMS_Fraud_Suspected__c', 'CMS_Opt_Out_Request__c', 'CMS_Vulnerable__c'],
       ['CMS_Primary_Flag__c'], [('CMS_Primary_Flag__c', 'notEqual', 'None')])
report('CMS_Reopened_Cases', 'Reopened Cases', 'Cases the customer reopened, by root cause', 'CMS_Cases', P,
       ['CaseNumber', 'Subject', 'Status', 'CMS_Category__c', 'CMS_Reopen_Count__c'],
       ['CMS_Root_Cause__c'], [('CMS_Reopen_Count__c', 'greaterThan', '0')], sums=('CMS_Reopen_Count__c',))

A = 'Case.CMS_AI_Decisions__r$'
report('CMS_AI_Accuracy', 'AI Accuracy by Item',
       'Reviewed = the agent accepted or changed the AI value; Overridden = changed. Accuracy = 1 - Overridden / Reviewed.',
       'CMS_Cases_AI', '',
       [A + 'Name', P + 'CaseNumber', A + 'AI_Value__c', A + 'Agent_Action__c', A + 'Final_Value__c', A + 'Override_Reason__c',
        A + 'Reviewed__c', A + 'Overridden__c'],
       [A + 'Job__c', A + 'Item__c'], [(A + 'Agent_Action__c', 'notEqual', 'Replaced')],
       date_col=A + 'Run_On__c', sums=(A + 'Reviewed__c', A + 'Overridden__c'))
report('CMS_AI_Cost', 'AI Cost by Month', 'What the AI calls cost, in US dollars (Claude tokens times the prices in CMS Setting)',
       'CMS_Cases_AI', '',
       [P + 'CaseNumber', A + 'Item__c', A + 'Model__c', A + 'Input_Tokens__c', A + 'Output_Tokens__c', A + 'Cost_USD__c'],
       [A + 'Run_On__c', A + 'Provider__c'], [(A + 'Cost_USD__c', 'greaterThan', '0')],
       date_col=A + 'Run_On__c', sums=(A + 'Input_Tokens__c', A + 'Output_Tokens__c', A + 'Cost_USD__c'))
K = 'CMS_Complaint__c$'
report('CMS_Complaints_Register', 'Complaints Register', 'All complaints with their deadlines', 'CMS_Complaints', K,
       ['Name', 'Case__c', 'Contact__c', 'Received_On__c', 'Acknowledge_Due__c', 'Acknowledged_On__c', 'Final_Response_Due__c',
        'Final_Response_On__c', 'Days_Open__c', 'Overdue__c', 'Outcome__c', 'Redress_Amount__c'],
       ['Status__c'], date_col='Received_On__c', sums=('Redress_Amount__c',))

# ---------------- Dashboard ----------------
write('dashboards/CMS_Dashboards.dashboardFolder-meta.xml', f'''<?xml version="1.0" encoding="UTF-8"?>
<DashboardFolder xmlns="{NS}">
    <accessType>Public</accessType>
    <name>CMS Dashboards</name>
    <publicFolderAccess>ReadWrite</publicFolderAccess>
</DashboardFolder>
''')

# (report, header, chart type, col, row, colspan)
COMPONENTS = [
    ('CMS_Open_By_Category', 'Open cases by category', 'BarStacked', 0, 0, 6),
    ('CMS_Flagged_Cases', 'Flagged cases', 'Donut', 6, 0, 6),
    ('CMS_SLA_Breached', 'SLA breached (open)', 'Bar', 0, 8, 4),
    ('CMS_AI_Accuracy', 'AI decisions by item', 'BarStacked', 4, 8, 8),
    ('CMS_AI_Cost', 'AI cost by month (USD)', 'Column', 0, 16, 6),
    ('CMS_Complaints_Register', 'Complaints by status', 'Bar', 6, 16, 6),
]
grid = ''
for rep, header, ctype, col, row, span in COMPONENTS:
    extra = ''
    if rep == 'CMS_AI_Cost':
        extra = ('<chartSummary><aggregate>Sum</aggregate><axisBinding>y</axisBinding>'
                 '<column>Case.CMS_AI_Decisions__r$Cost_USD__c</column></chartSummary>')
    if ctype == 'Donut':
        extra += '<showPercentage>true</showPercentage><showTotal>true</showTotal><showValues>false</showValues><legendPosition>Right</legendPosition>'
    else:
        extra += '<showValues>true</showValues><legendPosition>Bottom</legendPosition>'
    grid += f'''        <dashboardGridComponents>
            <colSpan>{span}</colSpan>
            <columnIndex>{col}</columnIndex>
            <dashboardComponent>
                <autoselectColumnsFromReport>{"false" if extra.startswith("<chartSummary") else "true"}</autoselectColumnsFromReport>
                <chartAxisRange>Auto</chartAxisRange>
                {extra}
                <componentType>{ctype}</componentType>
                <displayUnits>Auto</displayUnits>
                <drillEnabled>false</drillEnabled>
                <drillToDetailEnabled>false</drillToDetailEnabled>
                <enableHover>true</enableHover>
                <expandOthers>false</expandOthers>
                {"<groupingColumn>Case.CMS_AI_Decisions__r$Run_On__c</groupingColumn>" if rep == "CMS_AI_Cost" else ""}
                <header>{escape(header)}</header>
                <maxValuesDisplayed>12</maxValuesDisplayed>
                <report>CMS_Reports/{rep}</report>
                <sortBy>RowLabelAscending</sortBy>
                <useReportChart>false</useReportChart>
            </dashboardComponent>
            <rowIndex>{row}</rowIndex>
            <rowSpan>8</rowSpan>
        </dashboardGridComponents>
'''
write('dashboards/CMS_Dashboards/CMS_Service.dashboard-meta.xml', f'''<?xml version="1.0" encoding="UTF-8"?>
<Dashboard xmlns="{NS}">
    <backgroundEndColor>#FFFFFF</backgroundEndColor>
    <backgroundFadeDirection>Diagonal</backgroundFadeDirection>
    <backgroundStartColor>#FFFFFF</backgroundStartColor>
    <chartTheme>light</chartTheme>
    <colorPalette>unity</colorPalette>
    <dashboardChartTheme>light</dashboardChartTheme>
    <dashboardColorPalette>unity</dashboardColorPalette>
    <dashboardGridLayout>
{grid}        <numberOfColumns>12</numberOfColumns>
        <rowHeight>36</rowHeight>
    </dashboardGridLayout>
    <dashboardType>SpecifiedUser</dashboardType>
    <description>Case management overview: open work, flags, service levels, AI accuracy and cost, complaints.</description>
    <isGridLayout>true</isGridLayout>
    <runningUser>{RUN_AS}</runningUser>
    <textColor>#000000</textColor>
    <title>CMS Service</title>
    <titleColor>#000000</titleColor>
    <titleSize>12</titleSize>
</Dashboard>
''')
print('ok')
