@IsTest
private class OrdersApiMockTest {
    private static void get(String path, String token, Map<String, String> params) {
        RestRequest req = new RestRequest();
        req.requestURI = '/services/apexrest/orders-mock/v1/' + path;
        req.httpMethod = 'GET';
        if (token != null) {
            req.addHeader('X-Orders-Token', token);
        }
        if (params != null) {
            req.params.putAll(params);
        }
        RestContext.request = req;
        RestContext.response = new RestResponse();
        OrdersApiMock.doGet();
    }

    private static Map<String, Object> body() {
        return (Map<String, Object>) JSON.deserializeUntyped(RestContext.response.responseBody.toString());
    }

    @IsTest
    static void requiresAToken() {
        get('orders/ord_77d1e9', null, null);
        Assert.areEqual(401, RestContext.response.statusCode);
    }

    @IsTest
    static void returnsAnAccountAndAnOrderWithItsLines() {
        get('accounts/acct_8f3c2a', 'any', null);
        Assert.areEqual(200, RestContext.response.statusCode);
        Assert.areEqual('Northwind Plan Sponsor LLC', body().get('name'));

        get('orders/ord_77d1e9', 'any', null);
        Assert.areEqual(200, RestContext.response.statusCode);
        Assert.areEqual('sent', body().get('status'));
        Assert.areEqual(1, ((List<Object>) body().get('lines')).size());
    }

    @IsTest
    static void listsAnAccountsOrdersNewestFirstWithPaging() {
        get('accounts/acct_8f3c2a/orders', 'any', null);
        Map<String, Object> all = body();
        List<Object> items = (List<Object>) all.get('items');
        Assert.areEqual(2, items.size());
        Assert.areEqual('ord_77d1e9', ((Map<String, Object>) items[0]).get('id'));
        Assert.isNull(all.get('nextPage'));

        get('accounts/acct_8f3c2a/orders', 'any', new Map<String, String>{ 'page' => '1', 'pageSize' => '1' });
        Assert.areEqual(2, body().get('nextPage'));
        get('accounts/acct_8f3c2a/orders', 'any', new Map<String, String>{ 'page' => '2', 'pageSize' => '1' });
        Assert.isNull(body().get('nextPage'));
        Assert.areEqual('ord_52ab10', ((Map<String, Object>) ((List<Object>) body().get('items'))[0]).get('id'));
    }

    @IsTest
    static void unknownResourcesReturn404() {
        get('orders/ord_missing', 'any', null);
        Assert.areEqual(404, RestContext.response.statusCode);
        get('accounts/acct_missing', 'any', null);
        Assert.areEqual(404, RestContext.response.statusCode);
        get('widgets/1', 'any', null);
        Assert.areEqual(404, RestContext.response.statusCode);
    }
}
