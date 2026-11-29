package com.georgegxx.inventory_service.services;

import com.georgegxx.inventory_service.model.dtos.*;
import com.georgegxx.inventory_service.model.entities.Inventory;
import com.georgegxx.inventory_service.model.entities.InventoryReservation;
import com.georgegxx.inventory_service.model.enums.InventoryReservationStatus;
import com.georgegxx.inventory_service.repositories.InventoryCompensationRepository;
import com.georgegxx.inventory_service.repositories.InventoryRepository;
import com.georgegxx.inventory_service.repositories.InventoryReservationRepository;
import com.georgegxx.inventory_service.utils.JsonUtils;
import io.micrometer.core.instrument.Counter;
import io.micrometer.core.instrument.Gauge;
import io.micrometer.core.instrument.MeterRegistry;
import jakarta.annotation.PostConstruct;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.cache.Cache;
import org.springframework.cache.CacheManager;
import org.springframework.cache.annotation.Cacheable;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.data.domain.PageRequest;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.support.TransactionSynchronization;
import org.springframework.transaction.support.TransactionSynchronizationManager;

import java.util.*;
import java.time.Duration;
import java.time.Instant;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;
import java.util.function.Function;
import java.util.stream.Collectors;

@Service
@RequiredArgsConstructor
@Slf4j
public class InventoryService {

    private static final String PRODUCT_WITH_SKU_PREFIX = "Product with sku ";
    private static final String SKU_MUST_NOT_BE_NULL = "SKU must not be null";
    private static final String UNKNOWN_INVENTORY_ERROR = "Unknown inventory error";

    // Core dependencies injected via Lombok @RequiredArgsConstructor
    private final InventoryRepository inventoryRepository;
    private final InventoryCompensationRepository compensationRepository;
    private final InventoryReservationRepository reservationRepository;
    private final MeterRegistry meterRegistry;
    private final CacheManager cacheManager;
    // Self-reference provider to invoke @Transactional methods via the Spring AOP proxy
    private final ObjectProvider<InventoryService> self;

    @Value("${ecommerce.inventory-reservation.ttl:PT15M}")
    private Duration reservationTtl = Duration.ofMinutes(15);

    // In-memory metrics state (enables O(1) reads with zero SQL queries during Prometheus scrapes)
    private AtomicLong totalStockState = new AtomicLong(0);
    private AtomicLong compensationCountState = new AtomicLong(0);
    private Map<String, AtomicLong> skuStockState = new ConcurrentHashMap<>();
    private Map<String, AtomicLong> skuLowStockIndicator = new ConcurrentHashMap<>();
    private Counter stockDecrementsCounter;
    private Counter expiredReservationsCounter;

    /**
     * Initializes Prometheus metrics on application startup and syncs state from the database.
     */
    @PostConstruct
    public void initMetrics() {
        if (this.reservationTtl.isZero() || this.reservationTtl.isNegative()) {
            throw new IllegalStateException("Inventory reservation TTL must be positive");
        }
        // Register gauge for warehouse-wide total stock count
        Gauge.builder("ecommerce_inventory_stock_total", this.totalStockState,
                atomicLong -> atomicLong != null ? atomicLong.doubleValue() : 0.0)
                .description("Total available stock across all products in warehouse")
                .register(this.meterRegistry);

        Gauge.builder("inventory_compensations", this.compensationCountState,
                atomicLong -> atomicLong != null ? atomicLong.doubleValue() : 0.0)
                .description("Durable inventory compensations committed for cancelled orders")
                .register(this.meterRegistry);

        // Pre-register counter for stock decrements to optimize throughput and memory allocations
        this.stockDecrementsCounter = Counter.builder("inventory_stock_decrements_total")
                .description("Total stock units decremented across orders")
                .register(this.meterRegistry);

        this.expiredReservationsCounter = Counter.builder("ecommerce_inventory_reservations_expired_total")
                .description("Total inventory reservations expired by TTL leases")
                .register(this.meterRegistry);

        // Perform initial synchronization of stock counts from the database
        syncMetricsFromDatabase();
        this.compensationCountState.set(this.compensationRepository.count());
    }

    /**
     * Synchronizes both total stock and gauges by SKU.
     * Maintained for initial seed synchronization and compatibility with DataLoader.
     */
    public void registerAllSkuGauges() {
        syncMetricsFromDatabase();
    }

    /**
     * Reads all inventory records from the database, computes aggregate total units,
     * and initializes or updates in-memory metric gauges for every SKU.
     */
    public synchronized void syncMetricsFromDatabase() {
        List<Inventory> all = this.inventoryRepository.findAll();
        long total = 0;
        // Iterate through all inventory entries to accumulate total stock and register per-SKU gauges
        for (Inventory inv : all) {
            total += inv.getQuantity();
            updateSkuGaugeState(inv.getSku(), inv.getQuantity());
        }
        // Update the global in-memory gauge state
        this.totalStockState.set(total);
        log.info("Synchronized inventory metrics in memory: {} total units across {} SKUs", total, all.size());
    }

    /**
     * Lazily registers or updates Micrometer Gauges for a given SKU:
     * 1. Real-time SKU stock level gauge.
     * 2. Low stock threshold alert gauge (value 1 if < 5 units, else 0).
     */
    private void updateSkuGaugeState(String sku, long quantity) {
        // Update or register the real-time stock gauge for this SKU
        this.skuStockState.computeIfAbsent(sku, s -> {
            AtomicLong val = new AtomicLong(0);
                Gauge.builder("ecommerce_inventory_sku_stock", val,
                    atomicLong -> atomicLong == null ? 0.0 : atomicLong.doubleValue())
                    .tag("sku", s)
                    .description("Real-time available stock for SKU")
                    .register(this.meterRegistry);
            return val;
        }).set(quantity);

        // Update or register the low stock early warning gauge (< 5 units)
        this.skuLowStockIndicator.computeIfAbsent(sku, s -> {
            AtomicLong val = new AtomicLong(0);
                Gauge.builder("ecommerce_inventory_low_stock_gauge", val,
                    atomicLong -> atomicLong == null ? 0L : atomicLong.get())
                    .tag("sku", s)
                    .description("Early warning indicator (1 = Low Stock < 5 units, 0 = Healthy)")
                    .register(this.meterRegistry);
            return val;
        }).set(quantity < 5L ? 1L : 0L);
    }

    /**
     * Fast read-only check to determine if a product has available stock (> 0).
     * Uses Spring Cache ("inventory") to minimize database roundtrips.
     */
    @Transactional(readOnly = true)
    @Cacheable(cacheNames = "inventory", key = "#sku")
    public boolean isInStock(String sku) {
        return this.inventoryRepository.findBySku(sku)
                .filter(inv -> inv.getQuantity() > 0)
                .isPresent();
    }

    /**
     * Retrieves all inventory items in the system mapped to response DTOs.
     */
    @Transactional(readOnly = true)
    public List<InventoryResponse> getAllInventory() {
        return this.inventoryRepository.findAll().stream()
                .map(this::mapToInventoryResponse)
                .toList();
    }

    /**
     * Retrieves the inventory details for a specific SKU.
     * Returns a response with 0 quantity if the SKU does not exist.
     */
    @Transactional(readOnly = true)
    public InventoryResponse getInventoryBySku(String sku) {
        return this.inventoryRepository.findBySku(sku)
                .map(this::mapToInventoryResponse)
                .orElseGet(() -> InventoryResponse.builder().sku(sku).quantity(0L).build());
    }

    /**
     * Creates or updates stock for a given SKU request.
     * Delegates to updateStock via the self proxy to ensure Spring AOP transactions and cache eviction apply.
     */
    @Transactional
    public InventoryResponse saveOrUpdateInventory(InventoryRequest request) {
        Objects.requireNonNull(request, "InventoryRequest must not be null");
        return this.self.getObject().updateStock(request.getSku(), request.getQuantity());
    }

    /**
     * Atomic stock update with pessimistic locking on individual SKU.
     * Calculates the quantity delta to update in-memory total stock in O(1)
     * without triggering an expensive O(N) database scan.
     */
    @Transactional
    public InventoryResponse updateStock(String sku, Long quantity) {
        // Normalize quantity to prevent negative stock values
        long safeQty = Math.max(0L, Optional.ofNullable(quantity).orElse(0L));

        // Acquire pessimistic write lock on existing inventory record, or create a new one
        Optional<Inventory> existingOpt = this.inventoryRepository.findBySkuWithLock(sku);
        long oldQty;
        Inventory inventory;
        if (existingOpt.isPresent()) {
            inventory = existingOpt.get();
            Long currentQty = inventory.getQuantity();
            oldQty = currentQty != null ? currentQty : 0L;
            inventory.setQuantity(safeQty);
        } else {
            oldQty = 0L;
            inventory = Inventory.builder()
                    .sku(sku)
                    .quantity(safeQty)
                    .build();
        }

        // Persist the updated stock entity
        Inventory saved = this.inventoryRepository.save(inventory);

        long delta = safeQty - oldQty;
        afterCommit(() -> {
            this.totalStockState.addAndGet(delta);
            updateSkuGaugeState(saved.getSku(), saved.getQuantity());
            evictInventoryCache(sku);
            this.meterRegistry.counter("inventory_restock_total", "sku", saved.getSku()).increment();
            log.info("Stock updated for SKU {}: {} units (delta: {})", saved.getSku(), saved.getQuantity(), delta);
        });
        return mapToInventoryResponse(saved);
    }

    /**
     * Validates availability for multiple order items without acquiring database locks.
     * Used by orders-service / checkout to verify stock before payment processing.
     */
    @Transactional(readOnly = true)
    public BaseResponse areInStock(List<OrderItemsRequest> orderItems) {
        return Optional.ofNullable(orderItems)
                .filter(items -> !items.isEmpty())
                .map(this::validateItemsStockAvailability)
                .orElseGet(() -> new BaseResponse(null));
    }

    /**
     * Aggregates line items by SKU, bulk queries the database, and validates quantities.
     */
    private BaseResponse validateItemsStockAvailability(List<OrderItemsRequest> orderItems) {
        // Aggregate duplicate SKUs to get the total requested quantity per SKU
        Map<String, Long> requestedQuantities = aggregateQuantities(orderItems);

        // Bulk-fetch inventory records for all requested SKUs into an unmodifiable map
        Map<String, Inventory> inventoryMap = this.inventoryRepository.findBySkuIn(requestedQuantities.keySet())
                .stream()
                .collect(Collectors.collectingAndThen(
                        Collectors.toMap(
                                inventory -> Objects.requireNonNull(inventory.getSku(), SKU_MUST_NOT_BE_NULL),
                                Function.identity(),
                                (existing, replacement) -> existing
                        ),
                        Collections::unmodifiableMap
                ));

        // Validate stock levels and return error list if any SKU is missing or insufficient
        List<String> errorList = validateStockAvailability(requestedQuantities, inventoryMap, true);
        return new BaseResponse(errorList.isEmpty() ? null : errorList.toArray(String[]::new));
    }

    /**
     * Shared stock availability validation logic across areInStock and decrementStock.
     * Verifies existence and sufficiency, optionally incrementing out-of-stock Prometheus counters.
     */
    private List<String> validateStockAvailability(
            Map<String, Long> requestedQuantities,
            Map<String, Inventory> inventoryMap,
            boolean recordOutOfStockMetric) {
        List<String> errors = new ArrayList<>();
        requestedQuantities.forEach((sku, reqQty) -> {
            Inventory inv = inventoryMap.get(sku);
            if (inv == null) {
                // Item does not exist in inventory catalog
                errors.add(PRODUCT_WITH_SKU_PREFIX + sku + " does not exist in inventory");
            } else if (inv.getQuantity() < reqQty) {
                // Insufficient stock available
                errors.add(PRODUCT_WITH_SKU_PREFIX + sku + " has insufficient quantity (requested: "
                        + reqQty + ", available: " + inv.getQuantity() + ")");
                if (recordOutOfStockMetric) {
                    this.meterRegistry.counter("inventory_out_of_stock_events_total", "sku", sku).increment();
                }
            }
        });
        return errors;
    }

    /**
     * Atomic stock decrement with pessimistic locking across requested SKUs in sorted order.
     * Prevents database deadlocks by sorting SKUs before locking, validates availability,
     * deducts stock, updates Prometheus gauges, and evicts cache entries.
     */
    @Transactional
    @SuppressWarnings("java:S9395")
    public BaseResponse decrementStock(List<OrderItemsRequest> orderItems) {
        return decrementStockWithinTransaction(orderItems);
    }

    @Transactional
    public BaseResponse reserveOrder(String orderNumber, List<OrderItemsRequest> orderItems) {
        if (orderNumber == null || orderNumber.isBlank()) {
            throw new IllegalArgumentException("Order number is required for inventory reservation");
        }
        Map<String, Long> requestedQuantities = validateReservationItems(orderItems);
        if (this.reservationTtl.isZero() || this.reservationTtl.isNegative()) {
            throw new IllegalStateException("Inventory reservation TTL must be positive");
        }

        List<OrderItemsRequest> canonicalItems = toCanonicalItems(requestedQuantities);
        String itemsPayload = JsonUtils.toJson(canonicalItems);
        boolean inserted = this.reservationRepository.insertPendingIfAbsent(
                orderNumber,
                itemsPayload,
                Instant.now().plus(this.reservationTtl)
        ) == 1;
        InventoryReservation reservation = this.reservationRepository.findByIdForUpdate(orderNumber)
                .orElseThrow(() -> new IllegalStateException("Inventory reservation could not be loaded"));

        if (!inserted) {
            if (reservation.getStatus() != InventoryReservationStatus.PENDING
                    && reservation.getStatus() != InventoryReservationStatus.CONFIRMED) {
                return new BaseResponse(new String[]{"Inventory reservation was already released or expired"});
            }
            if (!Objects.equals(reservation.getItemsPayload(), itemsPayload)) {
                return new BaseResponse(new String[]{"Order number was already used for a different inventory reservation"});
            }
            return new BaseResponse(null);
        }

        BaseResponse result = decrementStockWithinTransaction(canonicalItems);
        if (result.hasErrors()) {
            this.reservationRepository.deleteById(orderNumber);
            return result;
        }
        return new BaseResponse(null);
    }

    @Transactional
    public BaseResponse confirmReservation(String orderNumber) {
        if (orderNumber == null || orderNumber.isBlank()) {
            throw new IllegalArgumentException("Order number is required to confirm inventory reservation");
        }
        InventoryReservation reservation = this.reservationRepository.findByIdForUpdate(orderNumber)
                .orElse(null);
        if (reservation == null) {
            return new BaseResponse(new String[]{"Inventory reservation does not exist"});
        }
        if (reservation.getStatus() == InventoryReservationStatus.COMPENSATED) {
            return new BaseResponse(null);
        }
        if (reservation.getStatus() != InventoryReservationStatus.PENDING
                && reservation.getStatus() != InventoryReservationStatus.CONFIRMED) {
            return new BaseResponse(new String[]{"Inventory reservation was already released or expired"});
        }
        if (reservation.getStatus() == InventoryReservationStatus.PENDING) {
            reservation.setStatus(InventoryReservationStatus.CONFIRMED);
            reservation.setExpiresAt(null);
            this.reservationRepository.save(reservation);
        }
        return new BaseResponse(null);
    }

    @Transactional
    public BaseResponse releaseReservation(String orderNumber) {
        if (orderNumber == null || orderNumber.isBlank()) {
            throw new IllegalArgumentException("Order number is required to release inventory reservation");
        }

        this.reservationRepository.insertReleasedIfAbsent(orderNumber);
        InventoryReservation reservation = this.reservationRepository.findByIdForUpdate(orderNumber)
                .orElseThrow(() -> new IllegalStateException("Inventory reservation release marker could not be loaded"));
        if (reservation.getStatus() == InventoryReservationStatus.PENDING) {
            List<OrderItemsRequest> items = parseReservationItems(reservation);
            BaseResponse result = restoreStockWithinTransaction(items);
            if (result.hasErrors()) {
                String details = result.errorMessages() == null
                        ? UNKNOWN_INVENTORY_ERROR
                        : String.join(", ", result.errorMessages());
                throw new IllegalStateException("Failed to restore stock for released reservation "
                        + orderNumber + ": " + details);
            }
            reservation.setStatus(InventoryReservationStatus.RELEASED);
            reservation.setExpiresAt(null);
            this.reservationRepository.save(reservation);
        }
        return new BaseResponse(null);
    }

    @Transactional
    public int expireDueReservations(int limit) {
        if (limit <= 0) {
            throw new IllegalArgumentException("Expiration batch size must be positive");
        }
        List<InventoryReservation> expiredReservations = this.reservationRepository.findExpiredForUpdate(
                InventoryReservationStatus.PENDING,
                Instant.now(),
                PageRequest.of(0, limit)
        );
        int releasedCount = 0;
        for (InventoryReservation reservation : expiredReservations) {
            if (reservation.getStatus() != InventoryReservationStatus.PENDING
                    || reservation.getExpiresAt() == null
                    || reservation.getExpiresAt().isAfter(Instant.now())) {
                continue;
            }
            BaseResponse result = restoreStockWithinTransaction(parseReservationItems(reservation));
            if (result.hasErrors()) {
                String details = result.errorMessages() == null
                        ? UNKNOWN_INVENTORY_ERROR
                        : String.join(", ", result.errorMessages());
                throw new IllegalStateException("Failed to restore stock for expired reservation "
                        + reservation.getOrderNumber() + ": " + details);
            }
            reservation.setStatus(InventoryReservationStatus.EXPIRED);
            reservation.setExpiresAt(null);
            this.reservationRepository.save(reservation);
            releasedCount++;
        }
        if (releasedCount > 0 && this.expiredReservationsCounter != null) {
            this.expiredReservationsCounter.increment(releasedCount);
        }
        return releasedCount;
    }

    @SuppressWarnings("java:S9395")
    private BaseResponse decrementStockWithinTransaction(List<OrderItemsRequest> orderItems) {
        if (orderItems == null || orderItems.isEmpty()) {
            return new BaseResponse(null);
        }

        // Aggregate quantities per SKU to handle repeated items
        Map<String, Long> requestedQuantities = aggregateQuantities(orderItems);

        // 1. Retrieve records locked for update in deterministic sorted order to prevent deadlocks
        List<String> sortedSkus = requestedQuantities.keySet().stream().sorted().toList();
        List<Inventory> lockedInventory = this.inventoryRepository.findBySkuInWithLock(sortedSkus);
        Map<String, Inventory> inventoryMap = lockedInventory.stream()
            .collect(Collectors.toMap(
                inventory -> Objects.requireNonNull(inventory.getSku(), SKU_MUST_NOT_BE_NULL),
                Function.identity(),
                (existing, replacement) -> existing,
                LinkedHashMap::new
            ));

        // 2. Validate stock within the same locked context (reusing shared validation)
        List<String> errors = validateStockAvailability(requestedQuantities, inventoryMap, true);
        if (!errors.isEmpty()) {
            return new BaseResponse(errors.toArray(String[]::new));
        }

        // 3. Safely discount stock and calculate total deducted units
        long totalUnitsDeducted = 0;
        for (Inventory inv : lockedInventory) {
            long reqQty = requestedQuantities.get(inv.getSku());
            long newQty = inv.getQuantity() - reqQty;
            inv.setQuantity(newQty);
            totalUnitsDeducted = Math.addExact(totalUnitsDeducted, reqQty);
        }

        // 4. Persist updated quantities; publish metrics and cache changes only after commit.
        this.inventoryRepository.saveAll(lockedInventory);
        long committedUnitsDeducted = totalUnitsDeducted;
        afterCommit(() -> {
            lockedInventory.forEach(inv -> updateSkuGaugeState(inv.getSku(), inv.getQuantity()));
            this.totalStockState.addAndGet(-committedUnitsDeducted);
            if (this.stockDecrementsCounter != null) {
                this.stockDecrementsCounter.increment(committedUnitsDeducted);
            } else {
                this.meterRegistry.counter("inventory_stock_decrements_total").increment(committedUnitsDeducted);
            }
            evictInventoryCaches(requestedQuantities.keySet());
        });

        return new BaseResponse(null);
    }

    /**
     * Compensating transaction: restores stock on order cancellations or Saga rollbacks.
     * Locks SKUs in sorted order to avoid deadlocks, restores quantities, updates metrics,
     * and invalidates cache entries.
     */
    @Transactional
    public BaseResponse incrementStock(List<OrderItemsRequest> orderItems) {
        return restoreStockWithinTransaction(orderItems);
    }

    private BaseResponse restoreStockWithinTransaction(List<OrderItemsRequest> orderItems) {
        if (orderItems == null || orderItems.isEmpty()) {
            return new BaseResponse(null);
        }

        // Aggregate quantities per SKU
        Map<String, Long> requestedQuantities = aggregateQuantities(orderItems);

        // Acquire pessimistic locks on target SKUs in sorted order
        List<String> sortedSkus = requestedQuantities.keySet().stream().sorted().toList();
        List<Inventory> lockedInventory = this.inventoryRepository.findBySkuInWithLock(sortedSkus);

        Set<String> foundSkus = lockedInventory.stream()
                .map(inventory -> Objects.requireNonNull(inventory.getSku(), SKU_MUST_NOT_BE_NULL))
                .collect(Collectors.toSet());
        List<String> missingSkus = sortedSkus.stream().filter(sku -> !foundSkus.contains(sku)).toList();
        if (!missingSkus.isEmpty()) {
            return new BaseResponse(missingSkus.stream()
                    .map(sku -> PRODUCT_WITH_SKU_PREFIX + sku + " does not exist in inventory")
                    .toArray(String[]::new));
        }

        // Restore stock quantities for each SKU
        long totalRestored = 0;
        for (Inventory inv : lockedInventory) {
            Long qty = requestedQuantities.get(inv.getSku());
            if (qty != null) {
                long newQty = Math.addExact(inv.getQuantity(), qty);
                inv.setQuantity(newQty);
                totalRestored = Math.addExact(totalRestored, qty);
            }
        }

        // Persist restored inventory and update metrics/cache only after commit.
        this.inventoryRepository.saveAll(lockedInventory);
        long committedTotalRestored = totalRestored;
        afterCommit(() -> {
            lockedInventory.forEach(inv -> updateSkuGaugeState(inv.getSku(), inv.getQuantity()));
            this.totalStockState.addAndGet(committedTotalRestored);
            evictInventoryCaches(requestedQuantities.keySet());
            log.info("Stock compensated/restored for SKUs: {} (total restored: {})", requestedQuantities.keySet(), committedTotalRestored);
        });

        return new BaseResponse(null);
    }

    @Transactional
    public BaseResponse compensateOrder(String orderNumber, List<OrderItemsRequest> orderItems) {
        if (orderNumber == null || orderNumber.isBlank()) {
            throw new IllegalArgumentException("Order number is required for inventory compensation");
        }
        if (orderItems == null || orderItems.isEmpty()
                || orderItems.stream().anyMatch(item -> item == null
                        || item.getSku() == null
                        || item.getSku().isBlank()
                        || item.getQuantity() == null
                        || item.getQuantity() <= 0)) {
            throw new IllegalArgumentException("Valid line items are required for inventory compensation");
        }

        if (this.compensationRepository.insertIfAbsent(orderNumber) == 0) {
            log.info("Inventory compensation for order #{} was already committed; ignoring duplicate", orderNumber);
            return new BaseResponse(null);
        }

        afterCommit(() -> this.compensationCountState.incrementAndGet());

        InventoryReservation reservation = this.reservationRepository.findByIdForUpdate(orderNumber).orElse(null);
        if (reservation != null && (reservation.getStatus() == InventoryReservationStatus.RELEASED
                || reservation.getStatus() == InventoryReservationStatus.EXPIRED)) {
            reservation.setStatus(InventoryReservationStatus.COMPENSATED);
            reservation.setExpiresAt(null);
            this.reservationRepository.save(reservation);
            log.info("Inventory for order #{} was already restored by its reservation release", orderNumber);
            return new BaseResponse(null);
        }
        if (reservation != null) {
            reservation.setStatus(InventoryReservationStatus.COMPENSATED);
            reservation.setExpiresAt(null);
            this.reservationRepository.save(reservation);
        }
        BaseResponse result = restoreStockWithinTransaction(orderItems);
        if (result.hasErrors()) {
            String details = result.errorMessages() == null
                    ? UNKNOWN_INVENTORY_ERROR
                    : String.join(", ", result.errorMessages());
            throw new IllegalStateException("Inventory compensation failed for order #" + orderNumber + ": " + details);
        }
        return result;
    }

    private Map<String, Long> validateReservationItems(List<OrderItemsRequest> orderItems) {
        if (orderItems == null || orderItems.isEmpty()
                || orderItems.stream().anyMatch(item -> item == null
                        || item.getSku() == null
                        || item.getSku().isBlank()
                        || item.getQuantity() == null
                        || item.getQuantity() <= 0)) {
            throw new IllegalArgumentException("Valid line items are required for inventory reservation");
        }
        return new TreeMap<>(aggregateQuantities(orderItems));
    }

    private List<OrderItemsRequest> toCanonicalItems(Map<String, Long> requestedQuantities) {
        return requestedQuantities.entrySet().stream()
                .map(entry -> OrderItemsRequest.builder()
                        .sku(entry.getKey())
                        .quantity(entry.getValue())
                        .build())
                .toList();
    }

    private List<OrderItemsRequest> parseReservationItems(InventoryReservation reservation) {
        if (reservation.getItemsPayload() == null || reservation.getItemsPayload().isBlank()) {
            throw new IllegalStateException("Pending inventory reservation has no item payload");
        }
        OrderItemsRequest[] parsed = JsonUtils.fromJson(reservation.getItemsPayload(), OrderItemsRequest[].class);
        if (parsed == null || parsed.length == 0) {
            throw new IllegalStateException("Pending inventory reservation has no line items");
        }
        return Arrays.asList(parsed);
    }

    /**
     * Evicts cached inventory entry for a single SKU.
     */
    private void evictInventoryCache(String sku) {
        if (this.cacheManager != null && sku != null) {
            Cache cache = this.cacheManager.getCache("inventory");
            if (cache != null) {
                cache.evict(sku);
            }
        }
    }

    /**
     * Evicts cached inventory entries for a collection of SKUs.
     */
    private void evictInventoryCaches(Collection<String> skus) {
        if (this.cacheManager != null && skus != null) {
            Cache cache = this.cacheManager.getCache("inventory");
            if (cache != null) {
                skus.forEach(cache::evict);
            }
        }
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
                    log.error("Failed to refresh inventory metrics/cache after database commit", ex);
                }
            }
        });
    }

    /**
     * Aggregates a list of order items by SKU, summing up requested quantities
     * and filtering out null or invalid entries.
     */
    private Map<String, Long> aggregateQuantities(List<OrderItemsRequest> orderItems) {
        Map<String, Long> quantitiesBySku = new HashMap<>();
        for (OrderItemsRequest item : Optional.ofNullable(orderItems).orElseGet(Collections::emptyList)) {
            if (item == null || item.getSku() == null) continue;
            long quantity = Optional.ofNullable(item.getQuantity()).orElse(0L);
            try {
                quantitiesBySku.merge(item.getSku(), quantity, (existing, addition) ->
                        Math.addExact(existing != null ? existing : 0L, addition != null ? addition : 0L));
            } catch (ArithmeticException ex) {
                throw new IllegalArgumentException(
                        "Requested quantity total exceeds the supported range for SKU " + item.getSku(), ex);
            }
        }
        return quantitiesBySku;
    }

    /**
     * Maps an Inventory JPA entity to an InventoryResponse DTO.
     */
    private InventoryResponse mapToInventoryResponse(Inventory inventory) {
        return InventoryResponse.builder()
                .id(inventory.getId())
                .sku(inventory.getSku())
                .quantity(inventory.getQuantity())
                .build();
    }
}
