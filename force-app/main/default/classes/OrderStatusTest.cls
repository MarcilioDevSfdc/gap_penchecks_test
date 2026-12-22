@IsTest
private class OrderStatusTest {
    @IsTest
    static void forwardMovesAreAllowed() {
        Assert.isTrue(OrderStatus.isForward('created', 'inProgress'));
        Assert.isTrue(OrderStatus.isForward('inProgress', 'sent'));
        Assert.isTrue(OrderStatus.isForward('sent', 'cleared'));
        Assert.isTrue(OrderStatus.isForward(null, 'inProgress'));
    }

    @IsTest
    static void backwardAndSameMovesAreRejected() {
        Assert.isFalse(OrderStatus.isForward('sent', 'inProgress'));
        Assert.isFalse(OrderStatus.isForward('cleared', 'sent'));
        Assert.isFalse(OrderStatus.isForward('sent', 'sent'));
    }

    @IsTest
    static void returnedOnlyFollowsSentOrCleared() {
        Assert.isTrue(OrderStatus.isForward('sent', 'returned'));
        Assert.isTrue(OrderStatus.isForward('cleared', 'returned'));
        Assert.isFalse(OrderStatus.isForward('inProgress', 'returned'));
        Assert.isFalse(OrderStatus.isForward('returned', 'cleared'));
        Assert.isFalse(OrderStatus.isForward('returned', 'returned'));
    }

    @IsTest
    static void unknownStatusIsNeverForward() {
        Assert.isFalse(OrderStatus.isForward('sent', 'bogus'));
        Assert.isFalse(OrderStatus.isKnown(null));
        Assert.isTrue(OrderStatus.isForward('legacy', 'sent'));
    }

    @IsTest
    static void eventTypeIsConvertedToStatus() {
        Assert.areEqual('sent', OrderStatus.fromEventType('order.sent'));
        Assert.areEqual('x', OrderStatus.fromEventType('x'));
        Assert.isNull(OrderStatus.fromEventType(null));
    }
}
