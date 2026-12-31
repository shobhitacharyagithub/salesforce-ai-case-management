"""Loads the fictional test cases into the org (refi-dev). Each insert starts the AI triage (about 1 US cent per case).

  python3 scripts/load_test_cases.py cases     # contacts + 19 cases (triage runs one after another, about 5 minutes)
  python3 scripts/load_test_cases.py followup  # case 19 through the email handler, to test duplicates (run after triage finished)
"""
import json, os, subprocess, sys, tempfile

HERE = os.path.dirname(__file__)
DATA = json.load(open(os.path.join(HERE, 'test_cases.json')))


def s(v):
    return "null" if v is None else "'" + v.replace('\\', '\\\\').replace("'", "\\'").replace('\n', '\\n') + "'"


def run(apex):
    with tempfile.NamedTemporaryFile('w', suffix='.apex', delete=False) as f:
        f.write(apex)
    out = subprocess.run(['sf', 'apex', 'run', '-o', 'refi-dev', '-f', f.name], capture_output=True, text=True).stdout
    for line in out.splitlines():
        if 'USER_DEBUG' in line or 'Error' in line or 'error' in line:
            print(line[-200:])


contacts = "Map<String, Id> ids = new Map<String, Id>();\n"
for c in DATA['contacts']:
    contacts += (f"for (Contact x : [SELECT Id FROM Contact WHERE Email = {s(c['email'])} LIMIT 1]) ids.put({s(c['key'])}, x.Id);\n"
                 f"if (!ids.containsKey({s(c['key'])})) {{ Contact x = new Contact(FirstName = {s(c['first'])}, LastName = {s(c['last'])}, Email = {s(c['email'])}); insert x; ids.put({s(c['key'])}, x.Id); }}\n")

if sys.argv[1:] == ['cases']:
    apex = contacts + "List<Case> cases = new List<Case>();\n"
    emails = {c['key']: c['email'] for c in DATA['contacts']}
    for c in DATA['cases']:
        email = emails.get(c['contact']) if c['contact'] else c.get('email')
        apex += (f"cases.add(new Case(Subject = {s(c['subject'])}, Description = {s(c['text'])}, Origin = {s(c['origin'])}, "
                 f"SuppliedEmail = {s(email)}, SuppliedName = {s(c.get('name'))}, "
                 f"ContactId = {'ids.get(' + s(c['contact']) + ')' if c['contact'] else 'null'}));\n")
    apex += "insert cases;\nSystem.debug('LOADED ' + cases.size());\n"
    run(apex)
elif sys.argv[1:] == ['followup']:
    f = DATA['followup']
    apex = (f"Messaging.InboundEmail e = new Messaging.InboundEmail();\n"
            f"e.fromAddress = 'jordan.rivera@example.com'; e.fromName = 'Jordan Rivera';\n"
            f"e.subject = {s(f['subject'])}; e.plainTextBody = {s(f['text'])};\n"
            f"e.toAddresses = new List<String>{{'cases@example.com'}};\n"
            f"Messaging.InboundEmailResult r = new CMS_EmailHandler().handleInboundEmail(e, new Messaging.InboundEnvelope());\n"
            f"System.debug('FOLLOWUP ' + r.success);\n")
    run(apex)
else:
    print(__doc__)
