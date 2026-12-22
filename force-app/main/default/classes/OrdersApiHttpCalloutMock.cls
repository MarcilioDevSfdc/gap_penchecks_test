/** Route-based HttpCalloutMock. Routes match the part of the endpoint after "/v1". */
@IsTest
public class OrdersApiHttpCalloutMock implements HttpCalloutMock {
    private class Route {
        Integer status;
        String body;
        Map<String, String> headers;
        Boolean throwTimeout = false;
    }

    private Map<String, Route> routes = new Map<String, Route>();
    public List<String> requestedPaths = new List<String>();
    public List<HttpRequest> requests = new List<HttpRequest>();

    public OrdersApiHttpCalloutMock add(String path, Integer status, String body) {
        return add(path, status, body, new Map<String, String>());
    }

    public OrdersApiHttpCalloutMock add(String path, Integer status, String body, Map<String, String> headers) {
        Route r = new Route();
        r.status = status;
        r.body = body;
        r.headers = headers;
        routes.put(path, r);
        return this;
    }

    public OrdersApiHttpCalloutMock addTimeout(String path) {
        Route r = new Route();
        r.throwTimeout = true;
        routes.put(path, r);
        return this;
    }

    public HttpResponse respond(HttpRequest req) {
        String path = req.getEndpoint().substringAfter('/v1');
        requestedPaths.add(path);
        requests.add(req);
        HttpResponse res = new HttpResponse();
        Route r = routes.get(path);
        if (r == null) {
            res.setStatusCode(404);
            res.setBody('{"error":"not_found"}');
            return res;
        }
        if (r.throwTimeout) {
            throw new CalloutException('Read timed out');
        }
        res.setStatusCode(r.status);
        res.setBody(r.body == null ? '' : r.body);
        for (String name : r.headers.keySet()) {
            res.setHeader(name, r.headers.get(name));
        }
        return res;
    }
}
