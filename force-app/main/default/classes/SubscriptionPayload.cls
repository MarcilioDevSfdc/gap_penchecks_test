/** Flattened view of one webhook event body. */
public with sharing class SubscriptionPayload {
    public String subscriptionId;
    public String eventId;
    public String eventType;
    public Datetime occurredAt;
    public String version;
    public String orderId;
    public String orderFriendlyId;
    public String accountId;
    public String accountFriendlyId;
    /** The JSON for this one event, stored in External_Events__c.Data__c. */
    public String rawJson;

    /** Accepts the spec body (one JSON object) and also a JSON array of them. */
    public static List<SubscriptionPayload> parse(String rawBody) {
        if (String.isBlank(rawBody)) {
            throw new SubscriptionException('Empty request body');
        }
        Object root;
        try {
            root = JSON.deserializeUntyped(rawBody);
        } catch (JSONException e) {
            throw new SubscriptionException('Malformed JSON: ' + e.getMessage());
        }
        Boolean isArray = root instanceof List<Object>;
        List<Object> items = isArray ? (List<Object>) root : new List<Object>{ root };
        if (items.isEmpty()) {
            throw new SubscriptionException('No events in request body');
        }

        List<SubscriptionPayload> payloads = new List<SubscriptionPayload>();
        for (Object item : items) {
            if (!(item instanceof Map<String, Object>)) {
                throw new SubscriptionException('Event must be a JSON object');
            }
            Map<String, Object> body = (Map<String, Object>) item;
            Map<String, Object> event = asMap(body.get('event'));
            Map<String, Object> data = asMap(body.get('data'));

            SubscriptionPayload p = new SubscriptionPayload();
            p.subscriptionId = OrdersApiModels.asString(body.get('subscriptionId'));
            p.eventId = OrdersApiModels.asString(event.get('id'));
            p.eventType = OrdersApiModels.asString(event.get('type'));
            p.version = OrdersApiModels.asString(event.get('version'));
            p.orderId = OrdersApiModels.asString(data.get('orderId'));
            p.orderFriendlyId = OrdersApiModels.asString(data.get('orderFriendlyId'));
            p.accountId = OrdersApiModels.asString(data.get('accountId'));
            p.accountFriendlyId = OrdersApiModels.asString(data.get('accountFriendlyId'));
            try {
                p.occurredAt = OrdersApiModels.toDatetime(event.get('occurredAt'));
            } catch (Exception e) {
                throw new SubscriptionException('Invalid event.occurredAt: ' + e.getMessage());
            }
            if (String.isBlank(p.eventId)) {
                throw new SubscriptionException('Missing event.id');
            }
            p.rawJson = isArray ? JSON.serialize(item) : rawBody;
            payloads.add(p);
        }
        return payloads;
    }

    private static Map<String, Object> asMap(Object value) {
        return value instanceof Map<String, Object> ? (Map<String, Object>) value : new Map<String, Object>();
    }
}
