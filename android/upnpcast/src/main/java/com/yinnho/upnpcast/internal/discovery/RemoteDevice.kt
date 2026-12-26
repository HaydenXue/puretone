package com.yinnho.upnpcast.internal.discovery

internal data class ServiceInfo(val serviceType: String, val controlURL: String)

internal data class RemoteDevice(
    val id: String,
    val displayName: String,
    val address: String,
    val model: String,
    val services: List<ServiceInfo>,
)
