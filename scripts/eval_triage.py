"""Compares the AI triage of the test cases with the expected answers in test_cases.json.
Run after load_test_cases.py has finished:  python3 scripts/eval_triage.py
"""
import json, os, subprocess

HERE = os.path.dirname(__file__)
DATA = json.load(open(os.path.join(HERE, 'test_cases.json')))
FLAGS = {'complaint': 'CMS_Complaint__c', 'hardship': 'CMS_Hardship__c', 'bereavement': 'CMS_Bereavement__c',
         'fraud': 'CMS_Fraud_Suspected__c', 'opt_out': 'CMS_Opt_Out_Request__c', 'vulnerable': 'CMS_Vulnerable__c'}

subjects = [c['subject'] for c in DATA['cases']] + [DATA['followup']['subject']]
q = ("SELECT Id, CaseNumber, Subject, Status, Priority, Owner.Name, CMS_Category__c, CMS_Triage_Status__c, CMS_Triage_Error__c, "
     "CMS_Escalation_Risk__c, CMS_Duplicate_Of__r.Subject, CMS_Duplicate_Score__c, " + ', '.join(FLAGS.values()) +
     " FROM Case WHERE Subject IN (" + ','.join("'" + s.replace("'", "\\'") + "'" for s in subjects) + ") ORDER BY CreatedDate DESC")
out = subprocess.run(['sf', 'data', 'query', '-o', 'refi-dev', '-q', q, '--json'], capture_output=True, text=True).stdout
rows = {}
for r in json.loads(out)['result']['records']:
    rows.setdefault(r['Subject'], r)        # newest per subject

cat_ok = prio_ok = prio_n = 0
flag_tp = flag_fp = flag_fn = flag_tn = 0
lines = []
for c in DATA['cases']:
    r = rows.get(c['subject'])
    if not r:
        lines.append(f"{c['id']:>2} MISSING"); continue
    if r['CMS_Triage_Status__c'] != 'Done':
        lines.append(f"{c['id']:>2} {r['CMS_Triage_Status__c']} {r.get('CMS_Triage_Error__c') or ''}"); continue
    e = c['expect']
    cok = r['CMS_Category__c'] in e['category_any']
    cat_ok += cok
    got = {k for k, f in FLAGS.items() if r[f]}
    want = set(e['flags'])
    for k in FLAGS:
        if k in got and k in want: flag_tp += 1
        elif k in got: flag_fp += 1
        elif k in want: flag_fn += 1
        else: flag_tn += 1
    p = ''
    if 'priority' in e:
        prio_n += 1
        prio_ok += r['Priority'] == e['priority']
        p = '' if r['Priority'] == e['priority'] else f" priority {r['Priority']} (want {e['priority']})"
    miss = want - got
    extra = got - want
    lines.append(f"{c['id']:>2} {r['CaseNumber']} {'ok ' if cok else 'CAT'} {r['CMS_Category__c']:<24} {r['Priority']:<6} risk {int(r['CMS_Escalation_Risk__c'] or 0):>3} "
                 f"flags {','.join(sorted(got)) or '-'}"
                 + (f"  MISSED {','.join(sorted(miss))}" if miss else '') + (f"  EXTRA {','.join(sorted(extra))}" if extra else '')
                 + p + f"  -> {r['Owner']['Name']}")
f = rows.get(DATA['followup']['subject'])
if f:
    lines.append(f"19 {f['CaseNumber']} follow-up: duplicate of '{(f.get('CMS_Duplicate_Of__r') or {}).get('Subject')}' score {f['CMS_Duplicate_Score__c']}")
print('\n'.join(lines))
n = len(DATA['cases'])
print(f"\nCategory right: {cat_ok}/{n}   Priority right: {prio_ok}/{prio_n}")
print(f"Flags: {flag_tp} found, {flag_fn} missed, {flag_fp} extra, {flag_tn} correctly absent "
      f"(recall {flag_tp / max(1, flag_tp + flag_fn):.0%}, precision {flag_tp / max(1, flag_tp + flag_fp):.0%})")
