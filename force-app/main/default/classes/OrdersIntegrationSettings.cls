/** Cached access to the Orders_Integration_Setting__mdt "Default" record. */
public without sharing class OrdersIntegrationSettings {
    @TestVisible
    private static Orders_Integration_Setting__mdt testSetting;

    public static Orders_Integration_Setting__mdt get() {
        if (testSetting != null) {
            return testSetting;
        }
        Orders_Integration_Setting__mdt setting = Orders_Integration_Setting__mdt.getInstance('Default');
        if (setting == null) {
            throw new SubscriptionException('Orders_Integration_Setting__mdt "Default" record is missing');
        }
        return setting;
    }

    public static Integer maxRetries() {
        Decimal value = get().Max_Retries__c;
        return value == null ? 3 : value.intValue();
    }

    public static Integer timeoutMs() {
        Decimal value = get().Callout_Timeout_Ms__c;
        return value == null ? 10000 : Math.min(value.intValue(), 120000);
    }
}
