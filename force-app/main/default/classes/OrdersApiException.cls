/**
 * Error returned by (or while calling) the Orders API.
 * Retryable errors are 429, 5xx and timeouts. Anything else is permanent.
 */
public class OrdersApiException extends Exception {
    public Integer statusCode;
    public Boolean isRetryable = false;
    public Integer retryAfterSeconds = 0;

    public OrdersApiException(String message, Integer statusCode, Boolean isRetryable, Integer retryAfterSeconds) {
        this(message);
        this.statusCode = statusCode;
        this.isRetryable = isRetryable;
        this.retryAfterSeconds = retryAfterSeconds == null ? 0 : retryAfterSeconds;
    }
}
