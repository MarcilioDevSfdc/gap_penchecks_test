/** Read-only client for the Orders API (GET /accounts/{id}, GET /orders/{id}). */
public without sharing class OrdersApiClient {
    public OrdersApiModels.AccountDto getAccount(String accountId) {
        return OrdersApiModels.parseAccount(get('/accounts/' + EncodingUtil.urlEncode(accountId, 'UTF-8')));
    }

    public OrdersApiModels.OrderDto getOrder(String orderId) {
        return OrdersApiModels.parseOrder(get('/orders/' + EncodingUtil.urlEncode(orderId, 'UTF-8')));
    }

    private String get(String path) {
        Orders_Integration_Setting__mdt settings = OrdersIntegrationSettings.get();
        HttpRequest req = new HttpRequest();
        req.setEndpoint(settings.Api_Base_Url__c + path);
        req.setMethod('GET');
        // The real API takes "Authorization: Bearer <token>". Salesforce intercepts that header on its own
        // endpoints (the in-org mock), so the mock is configured with a custom header name instead.
        String headerName = String.isBlank(settings.Auth_Header_Name__c) ? 'Authorization' : settings.Auth_Header_Name__c;
        req.setHeader(headerName, headerName == 'Authorization' ? 'Bearer ' + settings.Api_Token__c : settings.Api_Token__c);
        req.setHeader('Accept', 'application/json');
        req.setTimeout(OrdersIntegrationSettings.timeoutMs());

        HttpResponse res;
        try {
            res = new Http().send(req);
        } catch (CalloutException e) {
            throw new OrdersApiException('Callout failed: ' + e.getMessage(), 0, true, 0);
        }

        Integer code = res.getStatusCode();
        if (code >= 200 && code < 300) {
            return res.getBody();
        }
        Boolean retryable = code == 429 || code >= 500;
        Integer retryAfter = 0;
        String header = res.getHeader('Retry-After');
        if (String.isNotBlank(header) && header.trim().isNumeric()) {
            retryAfter = Integer.valueOf(header.trim());
        }
        throw new OrdersApiException('Orders API ' + path + ' returned HTTP ' + code, code, retryable, retryAfter);
    }
}
