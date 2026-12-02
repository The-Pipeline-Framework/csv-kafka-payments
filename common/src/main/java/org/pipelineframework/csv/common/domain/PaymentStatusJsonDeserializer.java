/*
 * Copyright (c) 2023-2025 Mariano Barcia
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *     http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

package org.pipelineframework.csv.common.domain;

import java.math.BigDecimal;
import java.util.UUID;
import tools.jackson.core.JsonParser;
import tools.jackson.databind.DeserializationContext;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ValueDeserializer;

final class PaymentStatusJsonDeserializer extends ValueDeserializer<PaymentStatus> {

  @Override
  public PaymentStatus deserialize(JsonParser parser, DeserializationContext context) {
    JsonNode node = context.readTree(parser);
    if (node.hasNonNull("approved")) {
      return toApproved(node.get("approved"), context);
    }
    if (node.hasNonNull("unapproved")) {
      return toUnapproved(node.get("unapproved"), context);
    }
    String type = node.path("type").asString("");
    if ("approved".equalsIgnoreCase(type)) {
      return toApproved(node, context);
    }
    if ("unapproved".equalsIgnoreCase(type) || "rejected".equalsIgnoreCase(type)) {
      return toUnapproved(node, context);
    }
    String status = node.path("status").asString("");
    if ("Rejected".equalsIgnoreCase(status)) {
      return toUnapproved(node, context);
    }
    if ("Complete".equalsIgnoreCase(status) || "Completed".equalsIgnoreCase(status)) {
      return toApproved(node, context);
    }
    if (!status.isBlank()) {
      return context.reportInputMismatch(
          PaymentStatus.class, "Unsupported PaymentStatus status value: %s", status);
    }
    return context.reportInputMismatch(
        PaymentStatus.class,
        "Unsupported PaymentStatus payload: unable to resolve approved/unapproved branch");
  }

  private static ApprovedPaymentStatus toApproved(JsonNode node, DeserializationContext context) {
    ApprovedPaymentStatus status = new ApprovedPaymentStatus();
    populate(status, node, context);
    return status;
  }

  private static UnapprovedPaymentStatus toUnapproved(
      JsonNode node, DeserializationContext context) {
    UnapprovedPaymentStatus status = new UnapprovedPaymentStatus();
    populate(status, node, context);
    return status;
  }

  private static void populate(
      PaymentStatus status, JsonNode node, DeserializationContext context) {
    status.setId(uuid(node, "id", context));
    status.setCustomerReference(text(node, "customerReference"));
    status.setReference(text(node, "reference"));
    status.setStatus(text(node, "status"));
    status.setMessage(text(node, "message"));
    status.setFee(decimal(node, "fee", context));
    status.setConversationId(requiredUuid(node, "conversationId", context));
    status.setStatusCode(longValue(node, "statusCode", context));
    status.setPaymentRecord(paymentRecord(node, context));
    status.setPaymentRecordId(requiredUuid(node, "paymentRecordId", context));
  }

  private static PaymentRecord paymentRecord(JsonNode node, DeserializationContext context) {
    JsonNode paymentRecord = node.get("paymentRecord");
    if (paymentRecord == null || paymentRecord.isNull()) {
      return null;
    }
    return context.readTreeAsValue(paymentRecord, PaymentRecord.class);
  }

  private static UUID requiredUuid(
      JsonNode node, String fieldName, DeserializationContext context) {
    UUID value = uuid(node, fieldName, context);
    if (value == null) {
      return context.reportInputMismatch(
          PaymentStatus.class, "Required PaymentStatus field '%s' is missing", fieldName);
    }
    return value;
  }

  private static UUID uuid(JsonNode node, String fieldName, DeserializationContext context) {
    String value = text(node, fieldName);
    if (value == null || value.isBlank()) {
      return null;
    }
    try {
      return UUID.fromString(value);
    } catch (IllegalArgumentException e) {
      return context.reportInputMismatch(
          PaymentStatus.class, "Invalid UUID for PaymentStatus field '%s': %s", fieldName, value);
    }
  }

  private static Long longValue(
      JsonNode node, String fieldName, DeserializationContext context) {
    JsonNode value = node.get(fieldName);
    if (value == null || value.isNull()) {
      return null;
    }
    if (value.isIntegralNumber()) {
      return value.longValue();
    }
    String text = value.asString("");
    if (text.isBlank()) {
      return null;
    }
    try {
      return Long.parseLong(text);
    } catch (NumberFormatException e) {
      return context.reportInputMismatch(
          PaymentStatus.class, "Invalid long for PaymentStatus field '%s': %s", fieldName, text);
    }
  }

  private static BigDecimal decimal(
      JsonNode node, String fieldName, DeserializationContext context) {
    JsonNode value = node.get(fieldName);
    if (value == null || value.isNull()) {
      return null;
    }
    if (value.isNumber()) {
      return value.decimalValue();
    }
    String text = value.asString("");
    if (text.isBlank()) {
      return null;
    }
    try {
      return new BigDecimal(text);
    } catch (NumberFormatException e) {
      return context.reportInputMismatch(
          PaymentStatus.class,
          "Invalid decimal for PaymentStatus field '%s': %s",
          fieldName,
          text);
    }
  }

  private static String text(JsonNode node, String fieldName) {
    JsonNode value = node.get(fieldName);
    return value == null || value.isNull() ? null : value.asString("");
  }
}
