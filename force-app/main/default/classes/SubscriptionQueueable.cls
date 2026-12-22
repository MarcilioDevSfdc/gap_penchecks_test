/**
 * Processes newly saved events asynchronously. It checks the governor limits first, handles as many
 * events as fit, and chains one new job for the rest and for events that hit a retryable API error.
 */
public without sharing class SubscriptionQueueable implements Queueable, Database.AllowsCallouts {
    /** An event needs at most 2 callouts (account and order). */
    private static final Integer CALLOUTS_PER_EVENT = 2;

    @TestVisible
    private static Integer calloutBuffer = 5;
    @TestVisible
    private static Decimal usageThreshold = 0.7;
    @TestVisible
    private static Integer maxEventsPerRun = 40;
    /** Ids that would have been chained. Set instead of enqueueing while a test runs. */
    @TestVisible
    private static List<Id> chainedIds;
    @TestVisible
    private static Integer chainedDelayMinutes;

    private List<Id> eventIds;

    public SubscriptionQueueable(List<Id> eventIds) {
        this.eventIds = eventIds;
    }

    public void execute(QueueableContext context) {
        List<External_Events__c> events = SubscriptionService.queryUnprocessed(eventIds);
        if (events.isEmpty()) {
            return;
        }

        List<External_Events__c> slice = new List<External_Events__c>();
        List<Id> leftover = new List<Id>();
        Integer calloutBudget = Limits.getLimitCallouts() - Limits.getCallouts() - calloutBuffer;
        Boolean headroom = hasHeadroom();
        for (External_Events__c ev : events) {
            Boolean fits = headroom &&
                slice.size() < maxEventsPerRun &&
                (slice.size() + 1) * CALLOUTS_PER_EVENT <= calloutBudget;
            if (fits) {
                slice.add(ev);
            } else {
                leftover.add(ev.Id);
            }
        }

        List<Id> next = new List<Id>(leftover);
        Integer delayMinutes = 0;
        if (!slice.isEmpty()) {
            try {
                SubscriptionService.ProcessResult result = SubscriptionService.processEvents(slice);
                next.addAll(result.retryIds);
                if (!result.retryIds.isEmpty()) {
                    delayMinutes = Math.min(10, Math.max(1, (Integer) Math.ceil(result.retryAfterSeconds / 60.0)));
                }
            } catch (Exception e) {
                recordUnexpectedError(slice, e);
            }
        }
        chain(next, delayMinutes);
    }

    private static void chain(List<Id> ids, Integer delayMinutes) {
        if (ids.isEmpty()) {
            return;
        }
        chainedIds = ids;
        chainedDelayMinutes = delayMinutes;
        if (Test.isRunningTest() || Limits.getQueueableJobs() >= Limits.getLimitQueueableJobs()) {
            return;
        }
        SubscriptionQueueable job = new SubscriptionQueueable(ids);
        if (delayMinutes > 0) {
            System.enqueueJob(job, delayMinutes);
        } else {
            System.enqueueJob(job);
        }
    }

    /** True while CPU, heap, SOQL and DML rows are all below the usage threshold. */
    @TestVisible
    private static Boolean hasHeadroom() {
        return Limits.getCpuTime() < Limits.getLimitCpuTime() * usageThreshold &&
            Limits.getHeapSize() < Limits.getLimitHeapSize() * usageThreshold &&
            Limits.getQueries() < Limits.getLimitQueries() * usageThreshold &&
            Limits.getDmlRows() < Limits.getLimitDmlRows() * usageThreshold;
    }

    private static void recordUnexpectedError(List<External_Events__c> slice, Exception e) {
        for (External_Events__c ev : slice) {
            ev.Error__c = ('Unexpected error: ' + e.getMessage()).abbreviate(32768);
        }
        Database.update(slice, false);
    }
}
