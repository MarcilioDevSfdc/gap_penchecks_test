/**
 * In-org stand-in for the (fictional) Orders API, served on the same Site:
 *   GET /orders-mock/v1/accounts/{id}
 *   GET /orders-mock/v1/accounts/{id}/orders?page=1&pageSize=50
 *   GET /orders-mock/v1/orders/{id}
 * Data comes from the static resource OrdersApiMockData. Any non-empty X-Orders-Token header is accepted.
 */
@RestResource(urlMapping='/orders-mock/v1/*')
global without sharing class OrdersApiMock {
    @TestVisible
    private static String testData;

    @HttpGet
    global static void doGet() {
        RestRequest req = RestContext.request;
        // "Authorization: Bearer" is reserved by the platform for sessions, so the mock reads X-Orders-Token.
        String token = headerValue(req, 'X-Orders-Token');
        if (String.isBlank(token)) {
            respond(401, error('unauthorized'));
            return;
        }

        List<String> parts = req.requestURI.substringAfter('/orders-mock/v1/').split('/');
        Map<String, Object> data = (Map<String, Object>) JSON.deserializeUntyped(loadData());
        Map<String, Object> accounts = (Map<String, Object>) data.get('accounts');
        Map<String, Object> orders = (Map<String, Object>) data.get('orders');

        if (parts.size() == 2 && parts[0] == 'accounts' && accounts.containsKey(parts[1])) {
            respond(200, JSON.serialize(accounts.get(parts[1])));
        } else if (parts.size() == 3 && parts[0] == 'accounts' && parts[2] == 'orders' && accounts.containsKey(parts[1])) {
            respond(200, JSON.serialize(ordersOfAccount(parts[1], orders, req.params)));
        } else if (parts.size() == 2 && parts[0] == 'orders' && orders.containsKey(parts[1])) {
            respond(200, JSON.serialize(orders.get(parts[1])));
        } else {
            respond(404, error('not_found'));
        }
    }

    private static Map<String, Object> ordersOfAccount(String accountId, Map<String, Object> orders, Map<String, String> params) {
        List<Map<String, Object>> matches = new List<Map<String, Object>>();
        for (Object o : orders.values()) {
            Map<String, Object> order = (Map<String, Object>) o;
            if ((String) order.get('accountId') == accountId) {
                matches.add(
                    new Map<String, Object>{
                        'id' => order.get('id'),
                        'friendlyId' => order.get('friendlyId'),
                        'accountId' => order.get('accountId'),
                        'status' => order.get('status'),
                        'amount' => order.get('amount'),
                        'updatedAt' => order.get('updatedAt')
                    }
                );
            }
        }
        // Newest first.
        for (Integer i = 1; i < matches.size(); i++) {
            Map<String, Object> key = matches[i];
            Integer j = i - 1;
            while (j >= 0 && (String) matches[j].get('updatedAt') < (String) key.get('updatedAt')) {
                matches[j + 1] = matches[j];
                j--;
            }
            matches[j + 1] = key;
        }
        Integer page = intParam(params, 'page', 1);
        Integer pageSize = intParam(params, 'pageSize', 50);
        Integer start = (page - 1) * pageSize;
        List<Map<String, Object>> items = new List<Map<String, Object>>();
        for (Integer i = start; i < Math.min(start + pageSize, matches.size()); i++) {
            items.add(matches[i]);
        }
        Boolean hasMore = start + pageSize < matches.size();
        return new Map<String, Object>{
            'items' => items,
            'page' => page,
            'pageSize' => pageSize,
            'nextPage' => hasMore ? (Object) (page + 1) : null
        };
    }

    private static String headerValue(RestRequest req, String name) {
        for (String key : req.headers.keySet()) {
            if (key.equalsIgnoreCase(name)) {
                return req.headers.get(key);
            }
        }
        return null;
    }

    private static Integer intParam(Map<String, String> params, String name, Integer fallback) {
        String raw = params.get(name);
        return String.isNotBlank(raw) && raw.isNumeric() && Integer.valueOf(raw) > 0 ? Integer.valueOf(raw) : fallback;
    }

    private static String loadData() {
        if (testData != null) {
            return testData;
        }
        return [SELECT Body FROM StaticResource WHERE Name = 'OrdersApiMockData' LIMIT 1].Body.toString();
    }

    private static String error(String code) {
        return JSON.serialize(new Map<String, String>{ 'error' => code });
    }

    private static void respond(Integer statusCode, String json) {
        RestResponse res = RestContext.response;
        res.statusCode = statusCode;
        res.addHeader('Content-Type', 'application/json');
        res.responseBody = Blob.valueOf(json);
    }
}
