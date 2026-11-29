import { Module } from '@nestjs/common';
import { APP_FILTER } from '@nestjs/core';
import { SentryGlobalFilter, SentryModule } from '@sentry/nestjs/setup';
import { TypeOrmModule } from '@nestjs/typeorm';
import { FulfillmentModule } from './fulfillment.module';
import { OutboxEventOrmEntity } from './infrastructure/persistence/entities/outbox-event.orm-entity';
import { ProcessedMessageOrmEntity } from './infrastructure/persistence/entities/processed-message.orm-entity';
import { ShipmentOrmEntity } from './infrastructure/persistence/entities/shipment.orm-entity';
import { TrackingEventOrmEntity } from './infrastructure/persistence/entities/tracking-event.orm-entity';
import { CreateFulfillmentSchema1795900000000 } from './infrastructure/persistence/migrations/create-fulfillment-schema-1795900000000';

@Module({
  imports: [
    SentryModule.forRoot(),
    TypeOrmModule.forRoot({
      type: 'postgres',
      host: process.env.DB_HOST || 'localhost',
      port: Number.parseInt(process.env.DB_PORT || '5437', 10),
      username: process.env.DB_USER || 'postgres',
      password: process.env.DB_PASSWORD || 'admin',
      database: process.env.DB_NAME || 'ms_fulfillment',
      entities: [ShipmentOrmEntity, TrackingEventOrmEntity, OutboxEventOrmEntity, ProcessedMessageOrmEntity],
      migrations: [CreateFulfillmentSchema1795900000000],
      migrationsRun: true,
      synchronize: false,
      logging: process.env.NODE_ENV === 'development',
      retryAttempts: 15,
      retryDelay: 2000,
    }),
    FulfillmentModule,
  ],
  providers: [{ provide: APP_FILTER, useClass: SentryGlobalFilter }],
})
export class AppModule {}
