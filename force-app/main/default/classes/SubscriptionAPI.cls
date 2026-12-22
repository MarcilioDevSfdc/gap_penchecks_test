/**
 * Entry point for the Orders webhook, exposed through the Site:
 *   POST https://<site-domain>/orders/services/apexrest/subscription
 * Verifies Orders-Signature = hex(HMAC_SHA256(secret, raw body)) before anything is saved.
 */
@RestResource(urlMapping='/subscription/*')
global without sharing class SubscriptionAPI {
    @TestVisible
    private static final String SIGNATURE_HEADER = 'Orders-Signature';

    @HttpPost
    global static void doPost() {
        RestRequest req = RestContext.request;
        Blob body = req.requestBody == null ? Blob.valueOf('') : req.requestBody;
        String received = headerValue(req, SIGNATURE_HEADER);
        String secret = OrdersIntegrationSettings.get().Webhook_Secret__c;

        if (!isValidSignature(body, received, secret)) {
            alertUnexpectedCallout(req, body, received);
            respond(401, '{"error":"invalid signature"}');
            return;
        }

        try {
            SubscriptionService.registerEvents(body.toString());
            respond(200, '{"received":true}');
        } catch (SubscriptionException e) {
            respond(400, JSON.serialize(new Map<String, String>{ 'error' => e.getMessage() }));
        } catch (Exception e) {
            // 5xx makes the sender retry the delivery.
            respond(500, JSON.serialize(new Map<String, String>{ 'error' => 'internal error' }));
        }
    }

    public static String computeSignature(Blob body, String secret) {
        Blob mac = Crypto.generateMac('hmacSHA256', body, Blob.valueOf(secret));
        return EncodingUtil.convertToHex(mac);
    }

    @TestVisible
    private static Boolean isValidSignature(Blob body, String received, String secret) {
        if (String.isBlank(received) || String.isBlank(secret)) {
            return false;
        }
        String expected = computeSignature(body, secret);
        String actual = received.trim().toLowerCase();
        if (expected.length() != actual.length()) {
            return false;
        }
        // Constant-time comparison.
        Integer diff = 0;
        for (Integer i = 0; i < expected.length(); i++) {
            diff |= expected.charAt(i) ^ actual.charAt(i);
        }
        return diff == 0;
    }

    private static String headerValue(RestRequest req, String name) {
        for (String key : req.headers.keySet()) {
            if (key.equalsIgnoreCase(name)) {
                return req.headers.get(key);
            }
        }
        return null;
    }

    private static void respond(Integer statusCode, String json) {
        RestResponse res = RestContext.response;
        res.statusCode = statusCode;
        res.addHeader('Content-Type', 'application/json');
        res.responseBody = Blob.valueOf(json);
    }

    private static void alertUnexpectedCallout(RestRequest req, Blob body, String received) {
        try {
            String alertEmail = OrdersIntegrationSettings.get().Alert_Email__c;
            if (String.isBlank(alertEmail)) {
                System.debug(LoggingLevel.ERROR, 'Alert_Email__c is not set: unexpected callout not reported by email');
                return;
            }
            String bodyText = body.size() > 0 ? body.toString() : '';
            Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
            mail.setToAddresses(new List<String>{ alertEmail });
            mail.setSubject('Unexpected callout rejected on the Orders webhook');
            mail.setPlainTextBody(
                'The Orders webhook rejected a request with a missing or invalid Orders-Signature.\n\n' +
                    'Time: ' + Datetime.now().formatGmt('yyyy-MM-dd HH:mm:ss') + ' UTC\n' +
                    'Remote address: ' + req.remoteAddress + '\n' +
                    'Signature header present: ' + (String.isNotBlank(received)) + '\n' +
                    'Body size (bytes): ' + body.size() + '\n\n' +
                    'Body (first 1000 characters):\n' + bodyText.abbreviate(1000)
            );
            Messaging.sendEmail(new List<Messaging.SingleEmailMessage>{ mail }, false);
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'Could not send alert email: ' + e.getMessage());
        }
    }
}
