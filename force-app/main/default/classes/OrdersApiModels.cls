/** DTOs for the Orders API responses, parsed untyped to avoid reserved words such as "currency". */
public with sharing class OrdersApiModels {
    public class AmountDto {
        public Decimal value;
        public String currencyCode;
    }

    public class LineDto {
        public String id;
        public String type;
        public String status;
        public AmountDto amount;
    }

    public class AccountDto {
        public String id;
        public String friendlyId;
        public String name;
        public String status;
        public Datetime updatedAt;
    }

    public class OrderDto {
        public String id;
        public String friendlyId;
        public String accountId;
        public String participantRef;
        public String status;
        public AmountDto amount;
        public List<LineDto> lines = new List<LineDto>();
        public Datetime createdAt;
        public Datetime updatedAt;
    }

    public static AccountDto parseAccount(String body) {
        Map<String, Object> m = (Map<String, Object>) JSON.deserializeUntyped(body);
        AccountDto dto = new AccountDto();
        dto.id = asString(m.get('id'));
        dto.friendlyId = asString(m.get('friendlyId'));
        dto.name = asString(m.get('name'));
        dto.status = asString(m.get('status'));
        dto.updatedAt = toDatetime(m.get('updatedAt'));
        return dto;
    }

    public static OrderDto parseOrder(String body) {
        Map<String, Object> m = (Map<String, Object>) JSON.deserializeUntyped(body);
        OrderDto dto = new OrderDto();
        dto.id = asString(m.get('id'));
        dto.friendlyId = asString(m.get('friendlyId'));
        dto.accountId = asString(m.get('accountId'));
        dto.participantRef = asString(m.get('participantRef'));
        dto.status = asString(m.get('status'));
        dto.amount = toAmount(m.get('amount'));
        dto.createdAt = toDatetime(m.get('createdAt'));
        dto.updatedAt = toDatetime(m.get('updatedAt'));
        Object rawLines = m.get('lines');
        if (rawLines instanceof List<Object>) {
            for (Object rawLine : (List<Object>) rawLines) {
                Map<String, Object> lm = (Map<String, Object>) rawLine;
                LineDto line = new LineDto();
                line.id = asString(lm.get('id'));
                line.type = asString(lm.get('type'));
                line.status = asString(lm.get('status'));
                line.amount = toAmount(lm.get('amount'));
                dto.lines.add(line);
            }
        }
        return dto;
    }

    public static String asString(Object value) {
        return value == null ? null : String.valueOf(value);
    }

    public static Datetime toDatetime(Object value) {
        if (value == null || String.isBlank(String.valueOf(value))) {
            return null;
        }
        return (Datetime) JSON.deserialize('"' + String.valueOf(value) + '"', Datetime.class);
    }

    private static AmountDto toAmount(Object value) {
        if (!(value instanceof Map<String, Object>)) {
            return null;
        }
        Map<String, Object> am = (Map<String, Object>) value;
        AmountDto dto = new AmountDto();
        String raw = asString(am.get('value'));
        dto.value = String.isBlank(raw) ? null : Decimal.valueOf(raw);
        dto.currencyCode = asString(am.get('currency'));
        return dto;
    }
}
