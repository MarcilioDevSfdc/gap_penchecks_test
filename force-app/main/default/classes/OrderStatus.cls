/**
 * Order lifecycle: created < inProgress < waitingForParticipant < sent < cleared.
 * "returned" is only valid after sent or cleared. Statuses never move backward.
 */
public with sharing class OrderStatus {
    public static final String RETURNED = 'returned';
    private static final List<String> RANKED = new List<String>{
        'created',
        'inProgress',
        'waitingForParticipant',
        'sent',
        'cleared',
        RETURNED
    };

    public static Integer rank(String status) {
        return status == null ? -1 : RANKED.indexOf(status);
    }

    public static Boolean isKnown(String status) {
        return rank(status) >= 0;
    }

    /** "order.sent" -> "sent" */
    public static String fromEventType(String eventType) {
        if (String.isBlank(eventType)) {
            return null;
        }
        return eventType.startsWith('order.') ? eventType.substringAfter('order.') : eventType;
    }

    /** True when moving from current to next is a valid forward move. */
    public static Boolean isForward(String current, String next) {
        Integer nextRank = rank(next);
        if (nextRank < 0) {
            return false;
        }
        Integer currentRank = rank(current);
        if (currentRank < 0) {
            return true;
        }
        if (current == RETURNED) {
            return false;
        }
        if (next == RETURNED) {
            return current == 'sent' || current == 'cleared';
        }
        return nextRank > currentRank;
    }
}
