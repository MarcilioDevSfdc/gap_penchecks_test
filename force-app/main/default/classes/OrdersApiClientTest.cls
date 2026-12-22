@IsTest
private class OrdersApiClientTest {
    @IsTest
    static void getOrderParsesLinesAndAmount() {
        OrdersApiHttpCalloutMock mock = OrdersTestDataFactory.standardMock();
        Test.setMock(HttpCalloutMock.class, mock);

        OrdersApiModels.OrderDto dto = new OrdersApiClient().getOrder(OrdersTestDataFactory.ORDER_A);

        Assert.areEqual('sent', dto.status);
        Assert.areEqual(1250.00, dto.amount.value);
        Assert.areEqual('USD', dto.amount.currencyCode);
        Assert.areEqual(1, dto.lines.size());
        Assert.areEqual('ol_1', dto.lines[0].id);
        Assert.areEqual(Datetime.newInstanceGmt(2026, 10, 1, 16, 20, 5), dto.createdAt);
        Assert.areEqual('mock-token', mock.requests[0].getHeader('X-Orders-Token'));
    }

    @IsTest
    static void getAccountParsesFields() {
        Test.setMock(HttpCalloutMock.class, OrdersTestDataFactory.standardMock());

        OrdersApiModels.AccountDto dto = new OrdersApiClient().getAccount(OrdersTestDataFactory.ACCOUNT_ID);

        Assert.areEqual('Northwind Plan Sponsor LLC', dto.name);
        Assert.areEqual('AC-260914-017-2231', dto.friendlyId);
        Assert.areEqual('active', dto.status);
    }

    @IsTest
    static void notFoundIsPermanent() {
        Test.setMock(HttpCalloutMock.class, new OrdersApiHttpCalloutMock());
        try {
            new OrdersApiClient().getOrder('ord_missing');
            Assert.fail('Expected OrdersApiException');
        } catch (OrdersApiException e) {
            Assert.areEqual(404, e.statusCode);
            Assert.isFalse(e.isRetryable);
        }
    }

    @IsTest
    static void rateLimitIsRetryableWithRetryAfter() {
        Test.setMock(
            HttpCalloutMock.class,
            new OrdersApiHttpCalloutMock().add('/orders/ord_1', 429, '', new Map<String, String>{ 'Retry-After' => '90' })
        );
        try {
            new OrdersApiClient().getOrder('ord_1');
            Assert.fail('Expected OrdersApiException');
        } catch (OrdersApiException e) {
            Assert.areEqual(429, e.statusCode);
            Assert.isTrue(e.isRetryable);
            Assert.areEqual(90, e.retryAfterSeconds);
        }
    }

    @IsTest
    static void serverErrorAndTimeoutAreRetryable() {
        Test.setMock(
            HttpCalloutMock.class,
            new OrdersApiHttpCalloutMock().add('/orders/ord_500', 503, '').addTimeout('/orders/ord_slow')
        );
        try {
            new OrdersApiClient().getOrder('ord_500');
            Assert.fail('Expected OrdersApiException');
        } catch (OrdersApiException e) {
            Assert.isTrue(e.isRetryable);
        }
        try {
            new OrdersApiClient().getOrder('ord_slow');
            Assert.fail('Expected OrdersApiException');
        } catch (OrdersApiException e) {
            Assert.isTrue(e.isRetryable);
            Assert.areEqual(0, e.statusCode);
        }
    }

    @IsTest
    static void authorizationHeaderIsUsedWhenConfigured() {
        OrdersIntegrationSettings.testSetting = new Orders_Integration_Setting__mdt(
            Api_Base_Url__c = 'https://orders.example.test/v1',
            Api_Token__c = 'secret-token',
            Auth_Header_Name__c = 'Authorization'
        );
        OrdersApiHttpCalloutMock mock = OrdersTestDataFactory.standardMock();
        Test.setMock(HttpCalloutMock.class, mock);

        new OrdersApiClient().getAccount(OrdersTestDataFactory.ACCOUNT_ID);

        Assert.areEqual('Bearer secret-token', mock.requests[0].getHeader('Authorization'));
        Assert.areEqual(10000, OrdersIntegrationSettings.timeoutMs());
        Assert.areEqual(3, OrdersIntegrationSettings.maxRetries());
    }
}
