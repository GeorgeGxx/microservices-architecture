package com.georgegxx.orders_service.controllers;

import com.georgegxx.orders_service.exceptions.IdempotencyConflictException;
import com.georgegxx.orders_service.exceptions.IdempotencyPayloadMismatchException;
import com.georgegxx.orders_service.exceptions.InsufficientStockException;
import jakarta.validation.ConstraintViolationException;
import com.georgegxx.orders_service.model.dtos.FunnelEventRequest;
import com.georgegxx.orders_service.model.dtos.OrderRequest;
import com.georgegxx.orders_service.model.dtos.OrderResponse;
import com.georgegxx.orders_service.services.OrderService;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.oauth2.jwt.Jwt;

import java.util.List;
import java.util.Map;
import java.util.Set;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.Mockito.*;

@ExtendWith(MockitoExtension.class)
class OrderControllerTest {

    @Mock
    private OrderService orderService;

    @InjectMocks
    private OrderController orderController;

    private OrderResponse sampleResponse(Long id, String orderNumber) {
        return new OrderResponse(
                id, orderNumber, "usr-123", "testuser", null, null,
                "Customer", "c@example.com", "123 St", "City", "12345",
                "555-1234", "Standard", null, null, 100.0, 10.0, 5.0, 115.0, "CARD"
        );
    }

    @Test
    @DisplayName("placeOrder should call service and return 201 Created")
    void testPlaceOrder() {
        OrderRequest req = new OrderRequest();
        OrderResponse resp = sampleResponse(1L, "ORD-001");
        Jwt jwt = mock(Jwt.class);
        when(jwt.getSubject()).thenReturn("usr-123");
        when(jwt.getClaimAsString("preferred_username")).thenReturn("testuser");
        when(orderService.placeOrder(req, "idem-123", "usr-123", "testuser")).thenReturn(resp);

        ResponseEntity<OrderResponse> response = orderController.placeOrder(req, jwt, "idem-123");

        assertThat(response.getStatusCode()).isEqualTo(HttpStatus.CREATED);
        assertThat(response.getBody()).isNotNull();
        assertThat(response.getBody().orderNumber()).isEqualTo("ORD-001");
        verify(orderService).placeOrder(req, "idem-123", "usr-123", "testuser");
    }

    @Test
    @DisplayName("placeOrder should prioritize standard Idempotency-Key header over X-Idempotency-Key")
    void testPlaceOrderWithStandardIdempotencyKey() {
        OrderRequest req = new OrderRequest();
        OrderResponse resp = sampleResponse(2L, "ORD-002");
        Jwt jwt = mock(Jwt.class);
        when(jwt.getSubject()).thenReturn("usr-123");
        when(jwt.getClaimAsString("preferred_username")).thenReturn("testuser");
        when(orderService.placeOrder(req, "std-key-456", "usr-123", "testuser")).thenReturn(resp);

        ResponseEntity<OrderResponse> response = orderController.placeOrder(req, jwt, "x-key-123", "std-key-456");

        assertThat(response.getStatusCode()).isEqualTo(HttpStatus.CREATED);
        verify(orderService).placeOrder(req, "std-key-456", "usr-123", "testuser");
    }

    @Test
    @DisplayName("placeOrder should tolerate a missing token and a blank standard idempotency key")
    void testPlaceOrderWithoutJwtAndWithBlankStandardKey() {
        OrderRequest req = new OrderRequest();
        OrderResponse resp = sampleResponse(3L, "ORD-003");
        when(orderService.placeOrder(req, "x-key-789", null, null)).thenReturn(resp);

        ResponseEntity<OrderResponse> response = orderController.placeOrder(req, null, "x-key-789", "   ");

        assertThat(response.getStatusCode()).isEqualTo(HttpStatus.CREATED);
        verify(orderService).placeOrder(req, "x-key-789", null, null);
    }

    @Test
    @DisplayName("recordFunnelEvent should delegate to service")
    void testRecordFunnelEvent() {
        FunnelEventRequest req = FunnelEventRequest.builder().eventType("CART_ADD").build();

        orderController.recordFunnelEvent(req);

        verify(orderService).recordFunnelEvent(req);
    }

    @Test
    @DisplayName("getAllOrders should return all orders if admin")
    void testGetAllOrdersAdmin() {
        Jwt jwt = mock(Jwt.class);
        when(jwt.getClaims()).thenReturn(Map.of("realm_access", Map.of("roles", List.of("ADMIN"))));
        OrderResponse resp = sampleResponse(1L, "ORD-ALL");
        when(orderService.getAllOrders()).thenReturn(List.of(resp));

        List<OrderResponse> list = orderController.getAllOrders(jwt);

        assertThat(list).hasSize(1);
        verify(orderService).getAllOrders();
    }

    @Test
    @DisplayName("getAllOrders should return user orders if regular user")
    void testGetAllOrdersUser() {
        Jwt jwt = mock(Jwt.class);
        when(jwt.getClaims()).thenReturn(Map.of("realm_access", Map.of("roles", List.of("USER"))));
        when(jwt.getSubject()).thenReturn("user-456");
        OrderResponse resp = sampleResponse(2L, "ORD-USER");
        when(orderService.getOrdersForUser("user-456")).thenReturn(List.of(resp));

        List<OrderResponse> list = orderController.getAllOrders(jwt);

        assertThat(list).hasSize(1);
        verify(orderService).getOrdersForUser("user-456");
    }

    @Test
    @DisplayName("cancelOrder should delegate to service")
    void testCancelOrder() {
        Jwt jwt = mock(Jwt.class);
        when(jwt.getSubject()).thenReturn("usr-1");
        when(jwt.getClaims()).thenReturn(Map.of("realm_access", Map.of("roles", List.of("USER"))));
        OrderResponse resp = sampleResponse(5L, "ORD-CANCEL");
        when(orderService.cancelOrder(5L, "usr-1", false)).thenReturn(resp);

        OrderResponse result = orderController.cancelOrder(5L, jwt);

        assertThat(result.orderNumber()).isEqualTo("ORD-CANCEL");
        verify(orderService).cancelOrder(5L, "usr-1", false);
    }

    @Test
    @DisplayName("cancelOrder should treat a missing token as an anonymous non-admin caller")
    void testCancelOrderWithoutJwt() {
        OrderResponse resp = sampleResponse(6L, "ORD-ANON");
        when(orderService.cancelOrder(6L, null, false)).thenReturn(resp);

        OrderResponse result = orderController.cancelOrder(6L, null);

        assertThat(result.orderNumber()).isEqualTo("ORD-ANON");
        verify(orderService).cancelOrder(6L, null, false);
    }

    @Test
    @DisplayName("shipOrder should delegate to service")
    void testShipOrder() {
        OrderResponse resp = sampleResponse(10L, "ORD-SHIP");
        when(orderService.shipOrder(10L)).thenReturn(resp);

        OrderResponse result = orderController.shipOrder(10L);

        assertThat(result.orderNumber()).isEqualTo("ORD-SHIP");
        verify(orderService).shipOrder(10L);
    }

    @Test
    @DisplayName("deliverOrder should delegate to service")
    void testDeliverOrder() {
        OrderResponse resp = sampleResponse(11L, "ORD-DELIVER");
        when(orderService.deliverOrder(11L)).thenReturn(resp);

        OrderResponse result = orderController.deliverOrder(11L);

        assertThat(result.orderNumber()).isEqualTo("ORD-DELIVER");
        verify(orderService).deliverOrder(11L);
    }

    @Test
    @DisplayName("placeOrderFallback should return 503 SERVICE_UNAVAILABLE for generic errors")
    void testPlaceOrderFallbackGeneric() {
        OrderRequest req = new OrderRequest();
        Jwt jwt = mock(Jwt.class);
        Throwable error = new RuntimeException("Downstream timeout");

        ResponseEntity<OrderResponse> response = orderController.placeOrderFallback(req, jwt, "key", error);

        assertThat(response.getStatusCode()).isEqualTo(HttpStatus.SERVICE_UNAVAILABLE);
    }

    @Test
    @DisplayName("placeOrderFallback should rethrow business exceptions")
    void testPlaceOrderFallbackBusinessExceptions() {
        OrderRequest req = new OrderRequest();
        Jwt jwt = mock(Jwt.class);

        IllegalArgumentException badInput = new IllegalArgumentException("Bad input");
        assertThatThrownBy(() -> orderController.placeOrderFallback(req, jwt, "key", badInput))
                .isInstanceOf(IllegalArgumentException.class);

        InsufficientStockException outOfStock = new InsufficientStockException("Out of stock");
        assertThatThrownBy(() -> orderController.placeOrderFallback(req, jwt, "key", outOfStock))
                .isInstanceOf(InsufficientStockException.class);

        IdempotencyConflictException conflict = new IdempotencyConflictException("Conflict");
        assertThatThrownBy(() -> orderController.placeOrderFallback(req, jwt, "key", conflict))
                .isInstanceOf(IdempotencyConflictException.class);

        RuntimeException wrappedState = new RuntimeException("wrapped", new IllegalStateException("State error"));
        assertThatThrownBy(() -> orderController.placeOrderFallback(req, jwt, "key", wrappedState))
                .isInstanceOf(IllegalStateException.class);

        IdempotencyPayloadMismatchException mismatch = new IdempotencyPayloadMismatchException("Payload differs");
        assertThatThrownBy(() -> orderController.placeOrderFallback(req, jwt, "key", mismatch))
                .isInstanceOf(IdempotencyPayloadMismatchException.class);

        ConstraintViolationException invalid = new ConstraintViolationException("invalid key", Set.of());
        assertThatThrownBy(() -> orderController.placeOrderFallback(req, jwt, "key", invalid))
                .isInstanceOf(ConstraintViolationException.class);

        RuntimeException wrappedMismatch = new RuntimeException(
                "wrapped", new IdempotencyPayloadMismatchException("mismatch"));
        assertThatThrownBy(() -> orderController.placeOrderFallback(req, jwt, "key", wrappedMismatch))
                .isInstanceOf(IdempotencyPayloadMismatchException.class);
    }

    @Test
    @DisplayName("placeOrderFallback should resolve the standard key and return 503 without a cause")
    void testPlaceOrderFallbackResolvesStandardKeyAndMissingCause() {
        Jwt jwt = mock(Jwt.class);
        when(jwt.getSubject()).thenReturn("usr-123");

        ResponseEntity<OrderResponse> withStandardKey = orderController.placeOrderFallback(
                null, jwt, "x-key", "std-key", new RuntimeException("timeout"));
        ResponseEntity<OrderResponse> withBlankStandardKey = orderController.placeOrderFallback(
                new OrderRequest(), jwt, "x-key", "  ", null);

        assertThat(withStandardKey.getStatusCode()).isEqualTo(HttpStatus.SERVICE_UNAVAILABLE);
        assertThat(withBlankStandardKey.getStatusCode()).isEqualTo(HttpStatus.SERVICE_UNAVAILABLE);
    }

    @Test
    @DisplayName("trackOrder should return 200 OK when order is found")
    void testTrackOrderFound() {
        OrderResponse resp = sampleResponse(8L, "4c5a7ac3-5298-45c1-ba16-6d575e021563");
        when(orderService.trackOrder("FDX-D1D28072")).thenReturn(java.util.Optional.of(resp));

        ResponseEntity<OrderResponse> response = orderController.trackOrder("FDX-D1D28072");

        assertThat(response.getStatusCode()).isEqualTo(HttpStatus.OK);
        assertThat(response.getBody()).isNotNull();
        assertThat(response.getBody().orderNumber()).isEqualTo("4c5a7ac3-5298-45c1-ba16-6d575e021563");
        verify(orderService).trackOrder("FDX-D1D28072");
    }

    @Test
    @DisplayName("trackOrder should return 404 NOT FOUND when order does not exist")
    void testTrackOrderNotFound() {
        when(orderService.trackOrder("UNKNOWN-CODE")).thenReturn(java.util.Optional.empty());

        ResponseEntity<OrderResponse> response = orderController.trackOrder("UNKNOWN-CODE");

        assertThat(response.getStatusCode()).isEqualTo(HttpStatus.NOT_FOUND);
        verify(orderService).trackOrder("UNKNOWN-CODE");
    }
}
