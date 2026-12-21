package com.follow.clash.service

// Ignore a stale package independently, but never hide a missing required package
// or unrelated Builder failures.
internal inline fun <reified MissingPackage : Exception> applyVpnAccessPackages(
    packages: Iterable<String>,
    requiredPackage: String? = null,
    add: (String) -> Unit,
) {
    for (name in packages.distinct()) {
        try {
            add(name)
        } catch (error: Exception) {
            if (error !is MissingPackage || name == requiredPackage) throw error
        }
    }
}
