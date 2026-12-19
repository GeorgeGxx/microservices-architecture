package com.georgegxx.orders_service.services;

import com.georgegxx.orders_service.model.dtos.OrderItemsRequest;
import com.georgegxx.orders_service.model.entities.InventoryCompensationTask;
import com.georgegxx.orders_service.model.enums.InventoryCompensationTaskStatus;
import com.georgegxx.orders_service.model.enums.InventoryTaskOperation;
import com.georgegxx.orders_service.repositories.InventoryCompensationTaskRepository;
import org.junit.jupiter.api.Test;
import org.springframework.data.domain.Pageable;

import java.time.Instant;
import java.util.List;
import java.util.Optional;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.*;
import static org.mockito.Mockito.*;

class InventoryCompensationTaskServiceTest {

    @Test
    void enqueueSerializesTheReservationForDurableRetry() {
        InventoryCompensationTaskRepository repository = mock(InventoryCompensationTaskRepository.class);
        InventoryCompensationTaskService service = new InventoryCompensationTaskService(repository);

        service.enqueue("ORD-PENDING", java.util.List.of(
                OrderItemsRequest.builder().sku("SKU-TEST-1").quantity(3L).build()
        ));

        verify(repository).insertIfAbsent(eq("ORD-PENDING"), contains("\"quantity\":3"));
    }

    @Test
    void recordFailureSchedulesBoundedRetryAndRetainsDiagnostic() {
        InventoryCompensationTaskRepository repository = mock(InventoryCompensationTaskRepository.class);
        InventoryCompensationTaskService service = new InventoryCompensationTaskService(repository);
        InventoryCompensationTask task = InventoryCompensationTask.builder()
                .orderNumber("ORD-RETRY")
                .itemsPayload("[]")
                .build();
        when(repository.findById("ORD-RETRY")).thenReturn(Optional.of(task));
        when(repository.save(any())).thenAnswer(invocation -> invocation.getArgument(0));

        service.recordFailure("ORD-RETRY", new IllegalStateException("Inventory unavailable"));

        assertEquals(1, task.getAttemptCount());
        assertEquals(InventoryCompensationTaskStatus.PENDING, task.getStatus());
        assertEquals("Inventory unavailable", task.getLastError());
        assertNotNull(task.getNextAttemptAt());
        verify(repository).save(task);
    }

    @Test
    void enqueueReservationReleasePersistsAPendingReleaseTask() {
        InventoryCompensationTaskRepository repository = mock(InventoryCompensationTaskRepository.class);
        InventoryCompensationTaskService service = new InventoryCompensationTaskService(repository);
        when(repository.save(any())).thenAnswer(invocation -> invocation.getArgument(0));

        service.enqueueReservationRelease("ORD-RELEASE");

        verify(repository).save(argThat(task ->
                "ORD-RELEASE".equals(task.getOrderNumber())
                        && "[]".equals(task.getItemsPayload())
                        && task.getOperation() == InventoryTaskOperation.RELEASE_RESERVATION
                        && task.getStatus() == InventoryCompensationTaskStatus.PENDING
                        && task.getAttemptCount() == 0
                        && task.getNextAttemptAt() != null));
    }

    @Test
    void enqueueReservationConfirmationPersistsAPendingConfirmTask() {
        InventoryCompensationTaskRepository repository = mock(InventoryCompensationTaskRepository.class);
        InventoryCompensationTaskService service = new InventoryCompensationTaskService(repository);
        when(repository.save(any())).thenAnswer(invocation -> invocation.getArgument(0));

        service.enqueueReservationConfirmation("ORD-CONFIRM");

        verify(repository).save(argThat(task ->
                "ORD-CONFIRM".equals(task.getOrderNumber())
                        && task.getOperation() == InventoryTaskOperation.CONFIRM_RESERVATION
                        && task.getStatus() == InventoryCompensationTaskStatus.PENDING));
    }

    @Test
    void findDueTasksReadsThePendingPage() {
        InventoryCompensationTaskRepository repository = mock(InventoryCompensationTaskRepository.class);
        InventoryCompensationTaskService service = new InventoryCompensationTaskService(repository);
        InventoryCompensationTask due = InventoryCompensationTask.builder().orderNumber("ORD-DUE").build();
        when(repository.findDueTasks(eq(InventoryCompensationTaskStatus.PENDING), any(Instant.class), any(Pageable.class)))
                .thenReturn(List.of(due));

        List<InventoryCompensationTask> tasks = service.findDueTasks(25);

        assertEquals(List.of(due), tasks);
        verify(repository).findDueTasks(
                eq(InventoryCompensationTaskStatus.PENDING),
                any(Instant.class),
                argThat(page -> page.getPageNumber() == 0 && page.getPageSize() == 25));
    }

    @Test
    void markCompletedClearsTheErrorAndSkipsMissingTasks() {
        InventoryCompensationTaskRepository repository = mock(InventoryCompensationTaskRepository.class);
        InventoryCompensationTaskService service = new InventoryCompensationTaskService(repository);
        InventoryCompensationTask task = InventoryCompensationTask.builder()
                .orderNumber("ORD-DONE")
                .lastError("previous failure")
                .build();
        when(repository.findById("ORD-DONE")).thenReturn(Optional.of(task));
        when(repository.findById("ORD-MISSING")).thenReturn(Optional.empty());
        when(repository.save(any())).thenAnswer(invocation -> invocation.getArgument(0));

        service.markCompleted("ORD-DONE");
        service.markCompleted("ORD-MISSING");

        assertEquals(InventoryCompensationTaskStatus.COMPLETED, task.getStatus());
        assertNull(task.getLastError());
        verify(repository).save(task);
        verify(repository, never()).save(argThat(saved -> "ORD-MISSING".equals(saved.getOrderNumber())));
    }

    @Test
    void recordFailureUsesTheExceptionNameAndCapsDelayAndMessage() {
        InventoryCompensationTaskRepository repository = mock(InventoryCompensationTaskRepository.class);
        InventoryCompensationTaskService service = new InventoryCompensationTaskService(repository);
        InventoryCompensationTask unnamed = InventoryCompensationTask.builder()
                .orderNumber("ORD-UNNAMED")
                .attemptCount(7)
                .build();
        InventoryCompensationTask verbose = InventoryCompensationTask.builder()
                .orderNumber("ORD-VERBOSE")
                .build();
        when(repository.findById("ORD-UNNAMED")).thenReturn(Optional.of(unnamed));
        when(repository.findById("ORD-VERBOSE")).thenReturn(Optional.of(verbose));
        when(repository.findById("ORD-ABSENT")).thenReturn(Optional.empty());
        when(repository.save(any())).thenAnswer(invocation -> invocation.getArgument(0));
        Instant before = Instant.now();

        service.recordFailure("ORD-UNNAMED", new IllegalStateException((String) null));
        service.recordFailure("ORD-VERBOSE", new IllegalStateException("x".repeat(1200)));
        service.recordFailure("ORD-ABSENT", new IllegalStateException("ignored"));

        assertEquals(8, unnamed.getAttemptCount());
        assertEquals("IllegalStateException", unnamed.getLastError());
        assertFalse(unnamed.getNextAttemptAt().isBefore(before.plusSeconds(256)));
        assertEquals(1000, verbose.getLastError().length());
        assertEquals("x".repeat(1000), verbose.getLastError());
        verify(repository, never()).save(argThat(saved -> "ORD-ABSENT".equals(saved.getOrderNumber())));
    }
}
