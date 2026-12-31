/**
 * One call to Claude through the org's "Claude" Named Credential (no key in code), with a JSON schema for the answer.
 * The callout must happen before any DML in the same transaction.
 */
public with sharing class CMS_Claude {

    public class ClaudeException extends Exception {}

    public class Result {
        public Map<String, Object> data;
        public String model;
        public Long inputTokens = 0;
        public Long outputTokens = 0;
        public Decimal cost = 0;
    }

    public static Result call(String systemPrompt, String userText, Map<String, Object> schema, Integer maxTokens) {
        CMS_Setting__mdt s = CMS_Settings.get();
        Map<String, Object> body = new Map<String, Object>{
            'model' => s.Claude_Model__c,
            'max_tokens' => maxTokens,
            'thinking' => new Map<String, Object>{ 'type' => 'between_tools' },     // no long reasoning: callouts stop at 120 s
            'system' => systemPrompt,
            'output_config' => new Map<String, Object>{
                'format' => new Map<String, Object>{ 'type' => 'json_schema', 'schema' => schema }
            },
            'messages' => new List<Object>{
                new Map<String, Object>{ 'role' => 'user', 'content' => userText }
            }
        };
        HttpRequest req = new HttpRequest();
        req.setEndpoint('callout:Claude/v1/messages');
        req.setMethod('POST');
        req.setHeader('content-type', 'application/json');
        req.setHeader('anthropic-version', '2023-06-01');
        req.setTimeout(120000);
        req.setBody(JSON.serialize(body));
        HttpResponse res = new Http().send(req);
        if (res.getStatusCode() != 200) {
            throw new ClaudeException('Claude returned HTTP ' + res.getStatusCode() + ': ' + res.getBody().left(300));
        }
        return parse(res.getBody());
    }

    @TestVisible
    static Result parse(String responseBody) {
        Map<String, Object> out = (Map<String, Object>) JSON.deserializeUntyped(responseBody);
        Result r = new Result();
        r.model = (String) out.get('model');
        Map<String, Object> usage = out.get('usage') == null ? new Map<String, Object>() : (Map<String, Object>) out.get('usage');
        r.inputTokens = tokens(usage, 'input_tokens') + tokens(usage, 'cache_creation_input_tokens') + tokens(usage, 'cache_read_input_tokens');
        r.outputTokens = tokens(usage, 'output_tokens');
        CMS_Setting__mdt s = CMS_Settings.get();
        r.cost = (r.inputTokens * CMS_Settings.num(s.Input_Price_Per_MTok__c, 0) + r.outputTokens * CMS_Settings.num(s.Output_Price_Per_MTok__c, 0)) / 1000000;
        r.cost = r.cost.setScale(4);

        Object stop = out.get('stop_reason');
        if (stop == 'refusal') throw new ClaudeException('Claude declined to answer for this case. Please set the values by hand.');
        if (stop == 'max_tokens') throw new ClaudeException('Claude ran out of room before finishing. Try again.');
        String text = '';
        for (Object block : (List<Object>) out.get('content')) {
            Map<String, Object> b = (Map<String, Object>) block;
            if (b.get('type') == 'text') text += (String) b.get('text');
        }
        text = text.trim();
        Integer a = text.indexOf('{'), z = text.lastIndexOf('}');
        if (a < 0 || z <= a) throw new ClaudeException('Claude did not reply with the expected data.');
        r.data = (Map<String, Object>) JSON.deserializeUntyped(text.substring(a, z + 1));
        return r;
    }

    static Long tokens(Map<String, Object> usage, String key) {
        Object v = usage.get(key);
        return v == null ? 0 : Long.valueOf(String.valueOf(v));
    }

    // ---------- small schema helpers ----------
    public static Map<String, Object> str() { return new Map<String, Object>{ 'type' => 'string' }; }
    public static Map<String, Object> bool() { return new Map<String, Object>{ 'type' => 'boolean' }; }
    public static Map<String, Object> whole() { return new Map<String, Object>{ 'type' => 'integer' }; }
    public static Map<String, Object> enumOf(List<String> values) { return new Map<String, Object>{ 'type' => 'string', 'enum' => values }; }
    public static Map<String, Object> arrayOf(Map<String, Object> item) { return new Map<String, Object>{ 'type' => 'array', 'items' => item }; }
    public static Map<String, Object> obj(Map<String, Object> props) {
        return new Map<String, Object>{
            'type' => 'object', 'additionalProperties' => false,
            'required' => new List<String>(props.keySet()), 'properties' => props
        };
    }
}
