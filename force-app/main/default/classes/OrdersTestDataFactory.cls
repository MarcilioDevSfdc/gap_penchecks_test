@IsTest
public class OrdersTestDataFactory {
    public static final String ACCOUNT_ID = 'acct_8f3c2a';
    public static final String ORDER_A = 'ord_77d1e9';
    public static final String ORDER_B = 'ord_52ab10';

    public static String accountJson(String id, String name) {
        return JSON.serialize(
            new Map<String, Object>{
                'id' => id,
                'friendlyId' => 'AC-260914-017-2231',
                'name' => name,
                'status' => 'active',
                'updatedAt' => '2026-10-12T14:03:11Z'
            }
        );
    }

    public static String orderJson(String id, String accountId, String status) {
        Map<String, Object> amount = new Map<String, Object>{ 'value' => '1250.00', 'currency' => 'USD' };
        return JSON.serialize(
            new Map<String, Object>{
                'id' => id,
                'friendlyId' => 'OR-' + id,
                'accountId' => accountId,
                'participantRef' => 'p_4411',
                'status' => status,
                'amount' => amount,
                'lines' => new List<Object>{
                    new Map<String, Object>{ 'id' => 'ol_1', 'type' => 'rollover', 'status' => status, 'amount' => amount }
                },
                'createdAt' => '2026-10-01T16:20:05Z',
                'updatedAt' => '2026-10-12T14:03:11Z'
            }
        );
    }

    /** Mock with the spec's account and two orders (ord_77d1e9 sent, ord_52ab10 cleared). */
    public static OrdersApiHttpCalloutMock standardMock() {
        return new OrdersApiHttpCalloutMock()
            .add('/accounts/' + ACCOUNT_ID, 200, accountJson(ACCOUNT_ID, 'Northwind Plan Sponsor LLC'))
            .add('/orders/' + ORDER_A, 200, orderJson(ORDER_A, ACCOUNT_ID, 'sent'))
            .add('/orders/' + ORDER_B, 200, orderJson(ORDER_B, ACCOUNT_ID, 'cleared'));
    }

    public static Map<String, Object> eventMap(String eventId, String type, String orderId, String occurredAt) {
        return new Map<String, Object>{
            'subscriptionId' => 'sub_a1b2c3d4e5f67890abcdef12',
            'event' => new Map<String, Object>{
                'id' => eventId,
                'type' => type,
                'occurredAt' => occurredAt,
                'version' => '1.0'
            },
            'data' => new Map<String, Object>{
                'orderId' => orderId,
                'orderFriendlyId' => 'OR-' + orderId,
                'accountId' => ACCOUNT_ID,
                'accountFriendlyId' => 'AC-260914-017-2231'
            }
        };
    }

    public static String eventBody(String eventId, String type, String orderId, String occurredAt) {
        return JSON.serialize(eventMap(eventId, type, orderId, occurredAt));
    }

    public static External_Events__c eventRecord(String eventId, String type, String orderId, Datetime occurredAt) {
        return new External_Events__c(
            Subscription_Id__c = 'sub_test',
            Event_Id__c = eventId,
            Event_Type__c = type,
            Occurred_At__c = occurredAt,
            Order_External_Id__c = orderId,
            Account_External_Id__c = ACCOUNT_ID,
            Processed__c = false,
            Retry_Count__c = 0
        );
    }

    /** Existing account and order, so the queueable only needs to move the status. */
    public static External_Order__c existingOrder(String orderId, String status) {
        Account account = new Account(Name = 'Existing', External_Id__c = ACCOUNT_ID);
        upsert account External_Id__c;
        External_Order__c order = new External_Order__c(
            Name = 'OR-' + orderId,
            External_Id__c = orderId,
            Account__c = account.Id,
            Status__c = status
        );
        insert order;
        return order;
    }

    public static List<Id> ids(List<SObject> records) {
        List<Id> result = new List<Id>();
        for (SObject r : records) {
            result.add(r.Id);
        }
        return result;
    }

    /** Runs the queueable like production would: in its own transaction, after the DML. */
    public static void runQueueable(List<Id> eventIds) {
        Test.startTest();
        System.enqueueJob(new SubscriptionQueueable(eventIds));
        Test.stopTest();
    }

    public static External_Events__c reload(Id eventId) {
        return [
            SELECT Id, Event_Id__c, Processed__c, Retry_Count__c, Error__c, Processing_Notes__c, Account__c, External_Order__c
            FROM External_Events__c
            WHERE Id = :eventId
        ];
    }
}
