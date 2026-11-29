import type { MigrationInterface, QueryRunner } from 'typeorm';

/** Creates the Fulfillment persistence schema without destructive synchronization. */
export class CreateFulfillmentSchema1795900000000 implements MigrationInterface {
  name = 'CreateFulfillmentSchema1795900000000';

  public async up(queryRunner: QueryRunner): Promise<void> {
    await queryRunner.query(`
      DO $$ BEGIN
        CREATE TYPE "shipments_status_enum" AS ENUM (
          'PENDING', 'AWAITING_PICKUP', 'DISPATCHED', 'IN_TRANSIT', 'DELIVERED', 'CANCELLED'
        );
      EXCEPTION WHEN duplicate_object THEN NULL;
      END $$;
    `);
    await queryRunner.query(`
      DO $$ BEGIN
        CREATE TYPE "tracking_events_status_enum" AS ENUM (
          'PENDING', 'AWAITING_PICKUP', 'DISPATCHED', 'IN_TRANSIT', 'DELIVERED', 'CANCELLED'
        );
      EXCEPTION WHEN duplicate_object THEN NULL;
      END $$;
    `);

    await queryRunner.query(`
      CREATE TABLE IF NOT EXISTS "shipments" (
        "id" uuid NOT NULL,
        "order_number" varchar(64) NOT NULL,
        "status" "shipments_status_enum" NOT NULL DEFAULT 'AWAITING_PICKUP',
        "carrier" varchar(50) NOT NULL DEFAULT 'DHL Express',
        "tracking_number" varchar(64) NOT NULL,
        "recipient_name" varchar(150) NOT NULL,
        "street" varchar(255) NOT NULL,
        "city" varchar(100) NOT NULL,
        "postal_code" varchar(20) NOT NULL,
        "phone" varchar(50),
        "items" jsonb,
        "dispatched_at" timestamptz,
        "delivered_at" timestamptz,
        "created_at" timestamptz NOT NULL DEFAULT now(),
        "updated_at" timestamp NOT NULL DEFAULT now(),
        CONSTRAINT "PK_fulfillment_shipments" PRIMARY KEY ("id")
      );
    `);
    await queryRunner.query(`
      CREATE UNIQUE INDEX IF NOT EXISTS "UQ_fulfillment_shipments_order_number"
      ON "shipments" ("order_number");
    `);
    await queryRunner.query(`
      CREATE UNIQUE INDEX IF NOT EXISTS "UQ_fulfillment_shipments_tracking_number"
      ON "shipments" ("tracking_number");
    `);

    await queryRunner.query(`
      CREATE TABLE IF NOT EXISTS "tracking_events" (
        "id" uuid NOT NULL,
        "shipment_id" uuid NOT NULL,
        "status" "tracking_events_status_enum" NOT NULL DEFAULT 'AWAITING_PICKUP',
        "location" varchar(150) NOT NULL,
        "description" text NOT NULL,
        "timestamp" timestamptz NOT NULL DEFAULT now(),
        CONSTRAINT "PK_fulfillment_tracking_events" PRIMARY KEY ("id"),
        CONSTRAINT "FK_fulfillment_tracking_events_shipment"
          FOREIGN KEY ("shipment_id") REFERENCES "shipments" ("id") ON DELETE CASCADE
      );
    `);
    await queryRunner.query(`
      CREATE INDEX IF NOT EXISTS "IDX_fulfillment_tracking_events_shipment_id"
      ON "tracking_events" ("shipment_id");
    `);

    await queryRunner.query(`
      CREATE TABLE IF NOT EXISTS "outbox_events" (
        "id" uuid NOT NULL DEFAULT gen_random_uuid(),
        "aggregate_type" varchar(64) NOT NULL,
        "aggregate_id" varchar(128) NOT NULL,
        "event_type" varchar(64) NOT NULL,
        "payload" text NOT NULL,
        "status" varchar(20) NOT NULL DEFAULT 'PENDING',
        "retry_count" integer NOT NULL DEFAULT 0,
        "created_at" timestamp NOT NULL DEFAULT now(),
        "locked_at" timestamp,
        "processed_at" timestamp,
        CONSTRAINT "PK_fulfillment_outbox_events" PRIMARY KEY ("id")
      );
    `);
    await queryRunner.query(`
      CREATE INDEX IF NOT EXISTS "IDX_fulfillment_outbox_events_status"
      ON "outbox_events" ("status");
    `);

    await queryRunner.query(`
      CREATE TABLE IF NOT EXISTS "processed_messages" (
        "message_id" varchar(128) NOT NULL,
        "consumer" varchar(64) NOT NULL,
        "event_type" varchar(64),
        "processed_at" timestamp NOT NULL DEFAULT now(),
        CONSTRAINT "PK_fulfillment_processed_messages" PRIMARY KEY ("message_id")
      );
    `);
  }

  public down(): Promise<void> {
    return Promise.reject(
      new Error(
        'This schema migration is intentionally irreversible to protect shipment and outbox data. Restore from a verified backup before any schema rollback.',
      ),
    );
  }
}
