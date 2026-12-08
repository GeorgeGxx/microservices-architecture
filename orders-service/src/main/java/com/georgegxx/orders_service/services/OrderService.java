package com.georgegxx.orders_service.services;

import com.georgegxx.orders_service.clients.InventoryClient;
import com.georgegxx.orders_service.clients.ProductsClient;
import com.georgegxx.orders_service.constants.OrderConstants;
import com.georgegxx.orders_service.events.OrderEvent;
import com.georgegxx.orders_service.exceptions.*;
import com.georgegxx.orders_service.model.dtos.*;
import com.georgegxx.orders_service.model.entities.*;
import com.georgegxx.orders_service.model.enums.OrderStatus;
import com.georgegxx.orders_service.repositories.OrderRepository;
import com.georgegxx.orders_service.utils.JsonUtils;
import io.github.resilience4j.circuitbreaker.CircuitBreaker;
import io.github.resilience4j.circuitbreaker.CircuitBreakerConfig;
import io.github.resilience4j.circuitbreaker.CircuitBreakerRegistry;
import io.micrometer.core.instrument.MeterRegistry;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.InitializingBean;
import org.springframework.cache.annotation.CacheEvict;
import org.springframework.cache.annotation.Cacheable;
import org.springframework.cache.annotation.Caching;
import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.security.access.AccessDeniedException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.support.TransactionSynchronization;
import org.springframework.transaction.support.TransactionSynchronizationManager;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.Duration;
import java.time.Instant;
import java.util.*;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CompletionException;
import java.util.function.Consumer;
import java.util.function.Function;
import java.util.function.Supplier;
import java.util.stream.Collectors;

import com.georgegxx.orders_service.model.entities.OutboxEvent;

@Service
@Slf4j
public class OrderService implements InitializingBean {

    private final OrderRepository orderRepository;
    private final InventoryClient inventoryClient;
    private final ProductsClient productsClient;
    private final KafkaTemplate<String, String> kafkaTemplate;
    private final CircuitBreakerRegistry circuitBreakerRegistry;
    private final MeterRegistry meterRegistry;
    private final IdempotencyManager idempotencyManager;
    private final OutboxService outboxService;
    private final InventoryCompensationTaskService inventoryCompensationTaskService;

    private CircuitBreaker inventoryCircuitBreaker;
    private CircuitBreaker productsCircuitBreaker;

    @org.springframework.beans.factory.annotation.Autowired
    public OrderService(
            OrderRepository orderRepository,
            InventoryClient inventoryClient,
            ProductsClient productsClient,
            KafkaTemplate<String, String> kafkaTemplate,
            CircuitBreakerRegistry circuitBreakerRegistry,
            MeterRegistry meterRegistry,
            IdempotencyManager idempotencyManager,
            OutboxService outboxService,
            InventoryCompensationTaskService inventoryCompensationTaskService) {
        this.orderRepository = orderRepository;
        this.inventoryClient = inventoryClient;
        this.productsClient = productsClient;
        this.kafkaTemplate = kafkaTemplate;
        this.circuitBreakerRegistry = circuitBreakerRegistry;
        this.meterRegistry = meterRegistry;
        this.idempotencyManager = idempotencyManager;
        this.outboxService = outboxService;
        this.inventoryCompensationTaskService = inventoryCompensationTaskService;
    }

    public OrderService(
            OrderRepository orderRepository,
            InventoryClient inventoryClient,
            ProductsClient productsClient,
            KafkaTemplate<String, String> kafkaTemplate,
            CircuitBreakerRegistry circuitBreakerRegistry,
            MeterRegistry meterRegistry,
            IdempotencyManager idempotencyManager,
            OutboxService outboxService) {
        this(orderRepository, inventoryClient, productsClient, kafkaTemplate, circuitBreakerRegistry, meterRegistry,
                idempotencyManager, outboxService, null);
    }

    public OrderService(
            OrderRepository orderRepository,
            InventoryClient inventoryClient,
            ProductsClient productsClient,
            KafkaTemplate<String, String> kafkaTemplate,
            CircuitBreakerRegistry circuitBreakerRegistry,
            MeterRegistry meterRegistry,
            IdempotencyManager idempotencyManager) {
        this(orderRepository, inventoryClient, productsClient, kafkaTemplate, circuitBreakerRegistry, meterRegistry, idempotencyManager, null);
    }

    @Override
    public void afterPropertiesSet() {
        CircuitBreakerConfig config = CircuitBreakerConfig.custom()
                .slidingWindowType(CircuitBreakerConfig.SlidingWindowType.COUNT_BASED)
                .slidingWindowSize(5)
                .minimumNumberOfCalls(3)
                .failureRateThreshold(50.0f)
                .waitDurationInOpenState(Duration.ofSeconds(15))
                .permittedNumberOfCallsInHalfOpenState(2)
                .automaticTransitionFromOpenToHalfOpenEnabled(true)
                .build();

        this.circuitBreakerRegistry.remove(OrderConstants.INVENTORY_SERVICE);
        this.circuitBreakerRegistry.remove(OrderConstants.PRODUCTS_SERVICE);
        this.circuitBreakerRegistry.remove(OrderConstants.ORDERS_SERVICE);

        this.inventoryCircuitBreaker = this.circuitBreakerRegistry.circuitBreaker(OrderConstants.INVENTORY_SERVICE, config);
        this.productsCircuitBreaker = this.circuitBreakerRegistry.circuitBreaker(OrderConstants.PRODUCTS_SERVICE, config);
    }

    @Caching(evict = {
            @CacheEvict(value = "orders", allEntries = true),
            @CacheEvict(value = "user_orders", allEntries = true)
    })
    @Transactional
    public OrderResponse placeOrder(OrderRequest orderRequest, String idempotencyKey, String userId, String username) {
        Optional<OrderResponse> cachedOrder = this.idempotencyManager.checkOrLock(idempotencyKey, orderRequest);
        if (cachedOrder.isPresent()) {
            return cachedOrder.get();
        }

        boolean reservationRequested = false;
        boolean rollbackReleaseRegistered = false;
        String orderNumber = UUID.randomUUID().toString();
        try {
            List<String> skus = orderRequest.getOrderItems().stream()
                    .map(item -> item != null ? item.getSku() : null)
                    .filter(Objects::nonNull)
                    .distinct()
                    .toList();

            org.springframework.security.core.context.SecurityContext capturedSecurityContext =
                    org.springframework.security.core.context.SecurityContextHolder.getContext();
            CompletableFuture<Map<String, ProductPriceResponse>> productsFuture =
                    CompletableFuture.supplyAsync(() -> {
                        org.springframework.security.core.context.SecurityContextHolder.setContext(capturedSecurityContext);
                        try {
                            return resolveAuthoritativePrices(skus);
                        } finally {
                            org.springframework.security.core.context.SecurityContextHolder.clearContext();
                        }
                    });
            CompletableFuture<Void> stockCheckFuture =
                    CompletableFuture.runAsync(() -> {
                        org.springframework.security.core.context.SecurityContextHolder.setContext(capturedSecurityContext);
                        try {
                            verifyInventoryStock(orderRequest.getOrderItems());
                        } finally {
                            org.springframework.security.core.context.SecurityContextHolder.clearContext();
                        }
                    });

            CompletableFuture.allOf(productsFuture, stockCheckFuture).join();

            Map<String, ProductPriceResponse> authoritativeProducts = productsFuture.join();
            validateProductAvailability(skus, authoritativeProducts);

            reservationRequested = true;
            if (TransactionSynchronizationManager.isSynchronizationActive()) {
                afterCompletion(
                        () -> {},
                        () -> enqueueInventoryReservationRelease(orderNumber)
                );
                rollbackReleaseRegistered = true;
            }
            reserveInventoryStock(orderNumber, orderRequest.getOrderItems());

            Order savedOrder = saveOrder(orderRequest, authoritativeProducts, userId, username, orderNumber);
            if (this.inventoryCompensationTaskService != null) {
                this.inventoryCompensationTaskService.enqueueReservationConfirmation(orderNumber);
            }
            afterCommit(() -> confirmInventoryReservation(orderNumber));
            publishOrderEvent(savedOrder, OrderStatus.PLACED);
            this.meterRegistry.counter("orders_placed_total", OrderConstants.STATUS_TAG, "SUCCESS").increment();

            OrderResponse orderResponse = mapOrderToOrderResponse(savedOrder);
            afterCompletion(
                    () -> this.idempotencyManager.saveCompleted(idempotencyKey, orderRequest, orderResponse),
                    () -> this.idempotencyManager.releaseLock(idempotencyKey)
            );
            return orderResponse;
        } catch (Exception ex) {
            log.error("Error encountered while processing placeOrder: {}", ex.getMessage());
            if (reservationRequested && !rollbackReleaseRegistered) {
                enqueueInventoryReservationRelease(orderNumber);
            }
            this.idempotencyManager.releaseLock(idempotencyKey);
            if (ex instanceof CompletionException ce && ce.getCause() instanceof RuntimeException re) {
                throw re;
            }
            throw ex;
        }
    }

    private void validateProductAvailability(List<String> skus, Map<String, ProductPriceResponse> authoritativeProducts) {
        List<String> unresolvedSkus = skus.stream()
                .filter(sku -> Optional.ofNullable(authoritativeProducts.get(sku))
                        .filter(p -> Boolean.TRUE.equals(p.getStatus()))
                        .isEmpty())
                .toList();
        if (!unresolvedSkus.isEmpty()) {
            throw new IllegalArgumentException("Some products do not exist or are inactive: " + unresolvedSkus);
        }
    }

    private BaseResponse callInventory(Supplier<BaseResponse> supplier, String unavailableMsg) {
        CircuitBreaker cb = Optional.ofNullable(this.inventoryCircuitBreaker)
                .orElseGet(() -> this.circuitBreakerRegistry.circuitBreaker(OrderConstants.INVENTORY_SERVICE));
        try {
            return cb.executeSupplier(supplier);
        } catch (Exception throwable) {
            log.error("Circuit Breaker triggered for inventory operation: {}", throwable.getMessage());
            throw new ServiceUnavailableException(unavailableMsg);
        }
    }

    private void verifyInventoryStock(List<OrderItemsRequest> orderItems) {
        BaseResponse result = callInventory(
                () -> this.inventoryClient.checkStock(orderItems),
                "Inventory service is currently unavailable or degraded."
        );
        if (result == null || result.hasErrors()) {
            this.meterRegistry.counter("orders_placed_total", OrderConstants.STATUS_TAG, "FAILED").increment();
            String errorMsg = (result != null && result.errorMessages() != null && result.errorMessages().length > 0)
                    ? String.join(", ", result.errorMessages())
                    : "Some of the requested products are not in stock";
            throw new InsufficientStockException(errorMsg);
        }
    }

    private void reserveInventoryStock(String orderNumber, List<OrderItemsRequest> orderItems) {
        BaseResponse result = callInventory(
                () -> this.inventoryClient.reserveOrder(
                        new InventoryReservationRequest(orderNumber, orderItems)
                ),
                "Failed to reserve inventory. Service unavailable."
        );
        if (result == null) {
            throw new ServiceUnavailableException("Inventory service returned no response while reserving stock.");
        }
        if (result.hasErrors()) {
            String details = result.errorMessages() != null ? String.join(", ", result.errorMessages()) : "Unknown error";
            throw new InsufficientStockException("Failed to reserve inventory: " + details);
        }
    }

    private void confirmInventoryReservation(String orderNumber) {
        BaseResponse response = callInventory(
                () -> this.inventoryClient.confirmReservation(orderNumber),
                "Failed to confirm inventory reservation. Service unavailable."
        );
        if (response == null || response.hasErrors()) {
            String details = response != null && response.errorMessages() != null
                    ? String.join(", ", response.errorMessages())
                    : "Inventory service returned no confirmation result";
            throw new ServiceUnavailableException("Failed to confirm inventory reservation: " + details);
        }
        if (this.inventoryCompensationTaskService != null) {
            this.inventoryCompensationTaskService.markCompleted(orderNumber);
        }
    }

    private Order saveOrder(
            OrderRequest req,
            Map<String, ProductPriceResponse> authoritativeProducts,
            String userId,
            String username,
            String orderNumber) {
        Order order = new Order();
        order.setOrderNumber(orderNumber);
        order.setUserId(userId);
        order.setUsername(username);
        order.setOrderStatus(OrderStatus.PLACED);
        order.assignItems(req.getOrderItems().stream()
                .map(item -> mapOrderItemRequestToOrderItem(item, order, authoritativeProducts))
                .toList());

        order.setCustomerName(req.getCustomerName());
        order.setCustomerEmail(req.getCustomerEmail());
        order.setShippingAddress(req.getShippingAddress());
        order.setCity(req.getCity());
        order.setPostalCode(req.getPostalCode());
        order.setPhone(req.getPhone());
        String delivery = Optional.ofNullable(req.getDeliveryMethod()).orElse(OrderConstants.DEFAULT_DELIVERY_METHOD);
        order.setDeliveryMethod(delivery);
        String carrier = delivery.toUpperCase(Locale.ROOT).contains("FEDEX")
                ? OrderConstants.CARRIER_FEDEX
                : OrderConstants.DEFAULT_CARRIER;
        order.setCarrier(carrier);
        String trackingPrefix = OrderConstants.CARRIER_FEDEX.equalsIgnoreCase(carrier)
                ? OrderConstants.TRACKING_PREFIX_FEDEX
                : OrderConstants.TRACKING_PREFIX;
        order.setTrackingNumber(trackingPrefix + UUID.randomUUID().toString().substring(0, 8).toUpperCase(Locale.ROOT));
        order.setPaymentMethod(Optional.ofNullable(req.getPaymentMethod()).orElse(OrderConstants.DEFAULT_PAYMENT_METHOD));

        double subtotal = roundCurrency(order.calculateSubtotal());
        double shipping = (subtotal >= OrderConstants.DEFAULT_FREE_SHIPPING_THRESHOLD_USD || subtotal == 0.0)
                ? 0.0 : OrderConstants.DEFAULT_SHIPPING_FEE_USD;
        double tax = roundCurrency(subtotal * OrderConstants.DEFAULT_TAX_RATE);
        order.setSubtotalAmount(subtotal);
        order.setShippingFee(shipping);
        order.setTaxAmount(tax);
        order.setTotalAmount(roundCurrency(subtotal + shipping + tax));

        return this.orderRepository.save(order);
    }

    private double roundCurrency(double amount) {
        return BigDecimal.valueOf(Math.max(0.0, amount)).setScale(2, RoundingMode.HALF_UP).doubleValue();
    }

    private void publishOrderEvent(Order order, OrderStatus status) {
        String payload = buildOrderEventPayload(order, status);
        OutboxEvent outboxEvent = recordOutboxEvent(order, status, payload);
        afterCommit(() -> dispatchOutboxEvent(outboxEvent, order, status, payload));
    }

    private void dispatchOutboxEvent(OutboxEvent outboxEvent, Order order, OrderStatus status, String payload) {
        if (this.outboxService != null && outboxEvent != null) {
            this.outboxService.publishImmediate(outboxEvent.getId(), OrderConstants.ORDERS_TOPIC, order.getOrderNumber(), payload);
        } else if (this.kafkaTemplate != null) {
            this.kafkaTemplate.send(OrderConstants.ORDERS_TOPIC, order.getOrderNumber(), payload)
                    .whenComplete((result, err) -> {
                        if (err != null) {
                            log.error("Failed to publish OrderEvent ({}) for order #{}: {}", status, order.getOrderNumber(), err.getMessage(), err);
                        } else {
                            log.info("Published OrderEvent ({}) for order #{}", status, order.getOrderNumber());
                        }
                    });
        }
    }

    private OutboxEvent recordOutboxEvent(Order order, OrderStatus status, String payload) {
        if (this.outboxService == null) {
            return null;
        }
        return this.outboxService.recordEvent(
                OrderConstants.ORDERS_TOPIC,
                order.getOrderNumber(),
                "ORDER_" + status.name(),
                payload
        );
    }

    private String buildOrderEventPayload(Order order, OrderStatus status) {
        List<OrderEvent.LineItem> eventItems = Optional.ofNullable(order.getOrderItems())
                .orElseGet(List::of)
                .stream()
                .map(item -> new OrderEvent.LineItem(item.getSku(), item.getQuantity()))
                .toList();

        return JsonUtils.toJson(new OrderEvent(
                order.getOrderNumber(),
                eventItems.size(),
                status,
                order.getCustomerName(),
                order.getShippingAddress(),
                order.getTrackingNumber(),
                order.getTotalAmount(),
                order.getUserId(),
                order.getUsername(),
                Instant.now(),
                Optional.ofNullable(order.getCreatedAt()).orElseGet(Instant::now),
                eventItems,
                order.getCustomerEmail(),
                order.getCity(),
                order.getPostalCode(),
                order.getPhone(),
                order.getDeliveryMethod(),
                order.getPaymentMethod()
        ));
    }

    private void enqueueInventoryReservationRelease(String orderNumber) {
        try {
            this.meterRegistry.counter("ecommerce_inventory_reservation_releases_total").increment();
            if (this.inventoryCompensationTaskService != null) {
                this.inventoryCompensationTaskService.enqueueReservationRelease(orderNumber);
            } else {
                BaseResponse response = callInventory(
                        () -> this.inventoryClient.releaseReservation(orderNumber),
                        "Failed to release inventory reservation. Service unavailable."
                );
                if (response == null || response.hasErrors()) {
                    String details = response != null && response.errorMessages() != null
                            ? String.join(", ", response.errorMessages())
                            : "Inventory service returned no reservation release result";
                    throw new IllegalStateException("Inventory reservation release failed: " + details);
                }
            }
        } catch (Exception e) {
            log.error("CRITICAL: Failed to persist or dispatch inventory reservation release for order #{}",
                    orderNumber, e);
        }
    }

    private Map<String, ProductPriceResponse> resolveAuthoritativePrices(List<String> skus) {
        CircuitBreaker cb = Optional.ofNullable(this.productsCircuitBreaker)
                .orElseGet(() -> this.circuitBreakerRegistry.circuitBreaker(OrderConstants.PRODUCTS_SERVICE));
        List<ProductPriceResponse> products;
        try {
            products = cb.executeSupplier(() -> this.productsClient.getProductPrices(skus));
        } catch (Exception throwable) {
            log.error("Circuit Breaker triggered for product prices resolution: {}", throwable.getMessage());
            products = Collections.emptyList();
        }
        return Optional.ofNullable(products)
                .orElseGet(Collections::emptyList)
                .stream()
                .filter(Objects::nonNull)
                .collect(Collectors.toUnmodifiableMap(
                        p -> p.getSku() != null ? p.getSku() : "",
                        Function.identity(),
                        (a, b) -> a
                ));
    }

    @Cacheable(value = "orders")
    public List<OrderResponse> getAllOrders() {
        return this.orderRepository.findAllWithItems().stream().map(this::mapOrderToOrderResponse).toList();
    }

    @Cacheable(value = "user_orders", key = "#userId")
    public List<OrderResponse> getOrdersForUser(String userId) {
        if (userId == null || userId.isBlank()) {
            return Collections.emptyList();
        }
        return this.orderRepository.findAllByUserIdWithItems(userId).stream().map(this::mapOrderToOrderResponse).toList();
    }

    @Caching(evict = {
            @CacheEvict(value = "orders", allEntries = true),
            @CacheEvict(value = "user_orders", allEntries = true)
    })
    @Transactional
    public OrderResponse cancelOrder(Long id, String currentUserId, boolean isAdmin) {
        Order order = findOrderForUpdate(id);
        if (!isAdmin && (order.getUserId() == null || !order.getUserId().equals(currentUserId))) {
            throw new AccessDeniedException("You are not authorized to cancel orders belonging to another account.");
        }
        order.cancel();
        Order updatedOrder = this.orderRepository.save(order);
        OrderResponse response = mapOrderToOrderResponse(updatedOrder);

        String payload = buildOrderEventPayload(updatedOrder, OrderStatus.CANCELLED);
        OutboxEvent outboxEvent = recordOutboxEvent(updatedOrder, OrderStatus.CANCELLED, payload);

        afterCommit(() -> {
            dispatchOutboxEvent(outboxEvent, updatedOrder, OrderStatus.CANCELLED, payload);
        });
        return response;
    }

    @Caching(evict = {
            @CacheEvict(value = "orders", allEntries = true),
            @CacheEvict(value = "user_orders", allEntries = true)
    })
    @Transactional
    public OrderResponse shipOrder(Long id) {
        return transitionOrderById(id, Order::ship, OrderStatus.SHIPPED);
    }

    @Caching(evict = {
            @CacheEvict(value = "orders", allEntries = true),
            @CacheEvict(value = "user_orders", allEntries = true)
    })
    @Transactional
    public OrderResponse deliverOrder(Long id) {
        return transitionOrderById(id, Order::deliver, OrderStatus.DELIVERED);
    }

    private OrderResponse transitionOrderById(Long id, Consumer<Order> transition, OrderStatus targetStatus) {
        Order order = findOrderForUpdate(id);
        transition.accept(order);
        Order updatedOrder = this.orderRepository.save(order);
        publishOrderEvent(updatedOrder, targetStatus);
        return mapOrderToOrderResponse(updatedOrder);
    }

    private Order findOrderForUpdate(Long id) {
        return this.orderRepository.findByIdWithItemsForUpdate(Objects.requireNonNull(id, OrderConstants.ORDER_ID_NOT_NULL_MSG))
                .orElseThrow(() -> new OrderNotFoundException(OrderConstants.ORDER_NOT_FOUND_PREFIX + id + OrderConstants.ORDER_NOT_FOUND_SUFFIX));
    }

    private void afterCommit(Runnable action) {
        if (!TransactionSynchronizationManager.isSynchronizationActive()) {
            action.run();
            return;
        }
        TransactionSynchronizationManager.registerSynchronization(new TransactionSynchronization() {
            @Override
            public void afterCommit() {
                try {
                    action.run();
                } catch (RuntimeException ex) {
                    log.error("Order committed, but a post-commit side effect failed", ex);
                }
            }
        });
    }

    private void afterCompletion(Runnable committed, Runnable rolledBack) {
        if (!TransactionSynchronizationManager.isSynchronizationActive()) {
            committed.run();
            return;
        }
        TransactionSynchronizationManager.registerSynchronization(new TransactionSynchronization() {
            @Override
            public void afterCommit() {
                try {
                    committed.run();
                } catch (RuntimeException ex) {
                    log.error("Failed to persist order idempotency result after commit", ex);
                }
            }

            @Override
            public void afterCompletion(int status) {
                if (status != TransactionSynchronization.STATUS_COMMITTED) {
                    try {
                        rolledBack.run();
                    } catch (RuntimeException ex) {
                        log.error("Failed to compensate side effects after order transaction rollback", ex);
                    }
                }
            }
        });
    }

    public OrderResponse mapOrderToOrderResponse(Order order) {
        List<OrderItemsResponse> items = Optional.ofNullable(order.getOrderItems())
                .orElseGet(Collections::emptyList)
                .stream()
                .map(i -> new OrderItemsResponse(i.getId(), i.getSku(), i.getPrice(), i.getQuantity()))
                .toList();
        return new OrderResponse(
                order.getId(),
                order.getOrderNumber(),
                order.getUserId(),
                order.getUsername(),
                Optional.ofNullable(order.getOrderStatus()).orElse(OrderStatus.PLACED),
                items,
                order.getCustomerName(),
                order.getCustomerEmail(),
                order.getShippingAddress(),
                order.getCity(),
                order.getPostalCode(),
                order.getPhone(),
                order.getDeliveryMethod(),
                order.getTrackingNumber(),
                order.getCarrier(),
                order.getSubtotalAmount(),
                order.getShippingFee(),
                order.getTaxAmount(),
                order.getTotalAmount(),
                order.getPaymentMethod()
        );
    }

    private OrderItems mapOrderItemRequestToOrderItem(
            OrderItemsRequest req, Order order, Map<String, ProductPriceResponse> authoritativeProducts) {
        ProductPriceResponse productPrice = authoritativeProducts.get(req.getSku());
        double authoritativePrice = (productPrice != null && productPrice.getPrice() != null)
                ? productPrice.getPrice() : 0.0;
        return OrderItems.builder()
                .id(req.getId())
                .sku(req.getSku())
                .price(authoritativePrice)
                .quantity(req.getQuantity())
                .order(order)
                .build();
    }

    @Transactional(readOnly = true)
    public Optional<OrderResponse> trackOrder(String identifier) {
        if (identifier == null || identifier.isBlank()) {
            return Optional.empty();
        }
        String cleaned = identifier.trim();

        Optional<Order> orderOpt = this.orderRepository.findByOrderNumberOrTrackingNumberWithItems(cleaned);
        if (orderOpt.isPresent()) {
            return orderOpt.filter(this::isAuthorizedToViewOrder).map(this::mapOrderToOrderResponse);
        }

        String numericStr = cleaned.toUpperCase(Locale.ROOT).startsWith("ORD-")
                ? cleaned.substring(4)
                : cleaned;
        try {
            Long id = Long.parseLong(numericStr);
            return this.orderRepository.findByIdWithItems(id)
                    .filter(this::isAuthorizedToViewOrder)
                    .map(this::mapOrderToOrderResponse);
        } catch (NumberFormatException ignored) {
            // Identifier is not numeric, lookup concluded without match
        }

        return Optional.empty();
    }

    private boolean isAuthorizedToViewOrder(Order order) {
        org.springframework.security.core.Authentication auth =
                org.springframework.security.core.context.SecurityContextHolder.getContext().getAuthentication();
        if (auth == null || !auth.isAuthenticated()) {
            return true;
        }
        if (com.georgegxx.orders_service.utils.SecurityUtils.isAdmin(auth)) {
            return true;
        }
        if (auth.getPrincipal() instanceof org.springframework.security.oauth2.jwt.Jwt jwt) {
            String callerId = com.georgegxx.orders_service.utils.SecurityUtils.getUserId(jwt);
            return callerId != null && callerId.equals(order.getUserId());
        }
        return false;
    }

    private static final Set<String> ALLOWED_FUNNEL_EVENTS = Set.of(
            "page_view", "product_view", "cart_add", "add_to_cart",
            "checkout_start", "checkout_started", "checkout_step",
            "checkout_complete", "checkout_abandon", "order_placed", "order_failed"
    );

    public void recordFunnelEvent(FunnelEventRequest request) {
        if (request == null || request.getEventType() == null) {
            return;
        }
        String normalized = request.getEventType().trim().toLowerCase(Locale.ROOT);
        String boundedType = ALLOWED_FUNNEL_EVENTS.contains(normalized) ? normalized : "other";
        this.meterRegistry.counter(OrderConstants.METRIC_ECOMMERCE_FUNNEL_EVENTS, OrderConstants.TAG_EVENT_TYPE, boundedType).increment();
    }

    @Caching(evict = {
            @CacheEvict(value = "orders", allEntries = true),
            @CacheEvict(value = "user_orders", allEntries = true)
    })
    @Transactional
    public void handleSagaPaymentCompleted(String orderNumber, String transactionRef) {
        if (orderNumber == null || orderNumber.isBlank()) {
            return;
        }
        this.orderRepository.findByOrderNumberWithItemsForUpdate(orderNumber).ifPresent(order -> {
            log.info("Saga forward transition: Payment confirmed (txn={}) for order #{}", transactionRef, orderNumber);
            this.meterRegistry.counter(OrderConstants.METRIC_SAGA_EVENTS, OrderConstants.TAG_EVENT, OrderConstants.EVENT_PAYMENT_COMPLETED).increment();
        });
    }

    @Caching(evict = {
            @CacheEvict(value = "orders", allEntries = true),
            @CacheEvict(value = "user_orders", allEntries = true)
    })
    @Transactional
    public void handleSagaFailureCompensation(String orderNumber, String reason) {
        if (orderNumber == null || orderNumber.isBlank()) {
            return;
        }
        this.orderRepository.findByOrderNumberWithItemsForUpdate(orderNumber).ifPresent(order -> {
            if (order.getOrderStatus() != OrderStatus.PLACED) {
                return;
            }
            order.cancel();
            Order updatedOrder = this.orderRepository.save(order);
            String payload = buildOrderEventPayload(updatedOrder, OrderStatus.CANCELLED);
            OutboxEvent outboxEvent = recordOutboxEvent(updatedOrder, OrderStatus.CANCELLED, payload);

            afterCommit(() -> {
                dispatchOutboxEvent(outboxEvent, updatedOrder, OrderStatus.CANCELLED, payload);
                log.warn("Saga backward compensation completed for order #{} (reason: {})", orderNumber, reason);
            });
        });
    }

    @Caching(evict = {
            @CacheEvict(value = "orders", allEntries = true),
            @CacheEvict(value = "user_orders", allEntries = true)
    })
    @Transactional
    public void handleSagaShipmentDispatched(String orderNumber, String trackingNumber, String carrier) {
        if (orderNumber == null || orderNumber.isBlank()) {
            return;
        }
        this.orderRepository.findByOrderNumberWithItemsForUpdate(orderNumber).ifPresent(order -> {
            if (order.getOrderStatus() != OrderStatus.PLACED) {
                return;
            }
            if (trackingNumber != null && !trackingNumber.isBlank()) {
                order.setTrackingNumber(trackingNumber);
            }
            if (carrier != null && !carrier.isBlank()) {
                order.setCarrier(carrier);
            }
            order.ship();
            Order updatedOrder = this.orderRepository.save(order);
            publishOrderEvent(updatedOrder, OrderStatus.SHIPPED);
            afterCommit(() -> {
                this.meterRegistry.counter(OrderConstants.METRIC_SAGA_EVENTS, OrderConstants.TAG_EVENT, OrderConstants.EVENT_SHIPMENT_DISPATCHED).increment();
            });
        });
    }

    @Caching(evict = {
            @CacheEvict(value = "orders", allEntries = true),
            @CacheEvict(value = "user_orders", allEntries = true)
    })
    @Transactional
    public void handleSagaShipmentDelivered(String orderNumber) {
        if (orderNumber == null || orderNumber.isBlank()) {
            return;
        }
        this.orderRepository.findByOrderNumberWithItemsForUpdate(orderNumber).ifPresent(order -> {
            if (order.getOrderStatus() != OrderStatus.SHIPPED) {
                return;
            }
            order.deliver();
            Order updatedOrder = this.orderRepository.save(order);
            publishOrderEvent(updatedOrder, OrderStatus.DELIVERED);
            afterCommit(() -> {
                this.meterRegistry.counter(OrderConstants.METRIC_SAGA_EVENTS, OrderConstants.TAG_EVENT, OrderConstants.EVENT_SHIPMENT_DELIVERED).increment();
            });
        });
    }
}
