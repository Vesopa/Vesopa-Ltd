package com.vesopaepos.drop

internal const val ORDER = "Ab12Cd34Ef56Gh78"
internal const val OTHER = "Zz98Yy76Xx54Ww32"

/** A message as drop_push_send.js sends it to Google: every value a string. */
internal fun message(
    key: String,
    stage: Int,
    state: String = "active",
    at: Long = 1_798_137_354,
    alert: Boolean = true,
    order: String = ORDER,
) = mapOf(
    "type" to "order",
    "order" to order,
    "number" to "12",
    "restaurant" to "The Test Kitchen",
    "delivery" to "1",
    "key" to key,
    "headline" to "Headline $key",
    "detail" to "Detail $key",
    "stage" to "$stage",
    "stages" to "5",
    "state" to state,
    "alert" to if (alert) "1" else "0",
    "at" to "$at",
)

/** The same as lib/data/push.dart hands to `live`. */
internal fun look(key: String, stage: Int, state: String = "active", order: String = ORDER) = mapOf<String, Any>(
    "order" to order,
    "number" to 12,
    "restaurant" to "The Test Kitchen",
    "delivery" to true,
    "key" to key,
    "headline" to "Headline $key",
    "detail" to "Detail $key",
    "stage" to stage,
    "stages" to 5,
    "state" to state,
)
