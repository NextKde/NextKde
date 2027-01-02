export function localText(i18n, values, fallback) {
    return values ? (values[i18n.language] || values.en || fallback || "") : (fallback || "");
}

function catalogErrorKey(text) {
    switch (text) {
    case "GitHub release request failed":
        return "Could not connect to GitHub. Check your network connection and try again.";
    case "Application source configuration is busy":
        return "The app catalog is in use. Please try again in a moment.";
    case "GitHub rate limit or access denied":
        return "GitHub request limit reached. Try again later.";
    case "Expected a published stable GitHub Release":
        return "No stable version is available from this source right now.";
    case "Missing unique catalog release attachment":
        return "The app catalog data is incomplete. Try again later.";
    case "Source refresh is already running":
    case "Invalid source configuration":
    case "Could not start the background app check.":
    case "Could not read installed applications.":
    case "Catalog signature is invalid":
    case "Catalog rollback or reused sequence":
    case "Catalog expired":
    case "Cannot save catalog":
        return text;
    case "Invalid catalog identity, sequence or applications":
    case "Invalid catalog dates":
    case "Invalid application entry":
    case "Catalogs cannot supply commands":
    case "Invalid optional publisher key":
    case "Missing catalog release selection":
    case "Invalid catalog release selection":
    case "Invalid widget plugin release descriptor":
    case "Invalid declarative plugin release descriptor":
    case "Invalid catalog icon":
        return "The app catalog data is incomplete. Try again later.";
    default:
        return "Could not refresh the app catalog. View the log for details.";
    }
}

export function catalogMessage(i18n, message) {
    const messages = String(message || "").split("\n").filter(line => line.trim()).map(function(line) {
        const separator = line.indexOf(": ");
        const detail = separator > 0 ? line.slice(separator + 2) : line;
        return i18n.tr(catalogErrorKey(detail.trim()));
    });
    return Array.from(new Set(messages)).join("\n");
}

export function developmentError(i18n, error) {
    switch (error) {
    case "": return "";
    case "Enable local development mode first":
    case "Invalid test package ID, name, icon, version or SHA-256":
    case "Use a direct GitHub Release download URL for a Flatpak bundle":
    case "The test package icon must be a local PNG up to 1024 pixels and 512 KiB":
    case "Cannot save the test package icon":
    case "Cannot save test package configuration":
        return i18n.tr(error);
    default:
        return appError(i18n, error);
    }
}

export function spatialError(i18n, error) {
    switch (error) {
    case "": return "";
    case "Download failed":
        return i18n.tr("Download failed. Check your connection and try again.");
    case "Resource check failed":
    case "Initialization failed":
    case "Cleanup failed":
    case "Update the platform service to enable the spatial wallpaper component":
        return i18n.tr(error);
    default:
        return i18n.tr("The spatial wallpaper service could not complete the operation. Please try again.");
    }
}

export function aiAgentError(i18n, errorCode, rawError) {
    if (!errorCode && !rawError) return "";
    switch (errorCode) {
    case "MISSING_SOURCE":
        return i18n.tr("Cannot find the KOS source checkout. Reinstall KOS from source first.");
    case "CATALOG_FETCH_FAILED":
        return i18n.tr("Failed to check AI service updates. View the log for details.");
    case "ENGINE_REQUIRED":
        return i18n.tr("Install the On-device AI engine first");
    case "ENGINE_UPGRADE_REQUIRED":
        return i18n.tr("Update On-device AI engine to use this service");
    case "NETWORK_ERROR":
        return i18n.tr("Network request failed. Check your connection and try again.");
    case "DOWNLOAD_TIMEOUT":
        return i18n.tr("Download timed out. Check your connection or proxy and try again.");
    case "CHECKSUM_MISMATCH":
        return i18n.tr("Downloaded file verification failed. Please retry.");
    case "FILE_TOO_LARGE":
        return i18n.tr("Downloaded file exceeded the size limit.");
    case "CANCELLED":
        return i18n.tr("Operation cancelled");
    case "INTERRUPTED":
        return i18n.tr("The operation stopped before it finished. View the log, then try again.");
    default:
        return i18n.tr("AI service operation failed. View the log for details.");
    }
}

export function formatBytes(i18n, value) {
    if (value === undefined || value === null || value === "" || Number(value) < 0 || !isFinite(Number(value)))
        return i18n.tr("Unknown");
    const bytes = Number(value);
    if (bytes < 1024) return Math.round(bytes) + " B";
    if (bytes < 1024 * 1024) return (bytes / 1024).toFixed(1) + " KiB";
    if (bytes < 1024 * 1024 * 1024) return (bytes / (1024 * 1024)).toFixed(1) + " MiB";
    return (bytes / (1024 * 1024 * 1024)).toFixed(2) + " GiB";
}

export function planDownloadBytes(plan) {
    const operations = plan && plan.operationSet ? plan.operationSet : [];
    let total = 0;
    for (let i = 0; i < operations.length; ++i) {
        const value = operations[i].downloadBytes;
        if (operations[i].sizeKnown === false || value === undefined || value === null || value === "" || Number(value) < 0 || !isFinite(Number(value)))
            return undefined;
        total += Number(value);
    }
    return operations.length ? total : undefined;
}

export function widgetStatusText(i18n, widget, testMode) {
    if (!widget) return "";
    if (widget.localImport) return i18n.tr("Imported from a local file.");
    if (!testMode && widget.catalogApproved === false)
        return i18n.tr("No version has been approved in this catalog.");
    if (widget.catalogActive === false)
        return i18n.tr("This plugin is unavailable from its source. Installed copies are kept.");
    if (widget.busy)
        return appStage(i18n, widget.stage);
    if (widget.installed && !widget.managed)
        return i18n.tr("Installed outside Settings. Updates and removal stay with its installer.");
    if (widget.installed)
        return i18n.tr("Managed by Settings. Installed widget plugins appear automatically in the widget gallery.");
    return i18n.tr("Install a widget plugin package from the catalogued GitHub Release.");
}

export function appStage(i18n, stage) {
    switch (stage) {
    case "check-update": return i18n.tr("Checking for updates…");
    case "status": return i18n.tr("Checking installation status…");
    case "check": case "configure": return i18n.tr("Checking dependencies…");
    case "release": return i18n.tr("Checking for updates…");
    case "download": return i18n.tr("Downloading source…");
    case "build": return i18n.tr("Building from source…");
    case "install": return i18n.tr("Installing…");
    case "update": return i18n.tr("Updating…");
    case "prepare-install": case "prepare-update": return i18n.tr("Preparing installation…");
    case "uninstall": return i18n.tr("Uninstalling…");
    case "cancelling": return i18n.tr("Cancelling…");
    default: return i18n.tr("Preparing…");
    }
}

export function appEnvironmentError(i18n, app) {
    if (app && app.format === "native-bundle") return !app.statusKnown && app.code ? appError(i18n, app.code) : "";
    const environment = (app && app.flatpak) ? app.flatpak : ({});
    if (environment.known || !environment.error) return "";
    if (environment.errorCode === "CATALOG_BUSY" || environment.error === "Application source configuration is busy")
        return appError(i18n, "CATALOG_BUSY");
    if (environment.errorCode === "FLATPAK_NOT_INSTALLED" || environment.errorCode === "WORKER_UNAVAILABLE")
        return appError(i18n, environment.errorCode);
    return i18n.tr("Could not check the Flatpak environment. Check again; if the problem persists, repair Flatpak and the KOS installation backend.");
}

export function appStatusText(i18n, app, testMode) {
    if (!app) return "";
    if (!testMode && app.catalogApproved === false)
        return i18n.tr("No version has been approved in this catalog.");
    if (app.catalogActive === false)
        return i18n.tr("This app is unavailable from its source. Installed copies are kept.");
    if (app.format === "native-bundle") {
        if (app.busy) return appStage(i18n, app.stage);
        if (app.code && app.code !== "CANCELLED") return appFailureText(i18n, app);
        return app.installed ? i18n.tr("Settings manages this native copy. Other installations are kept separate.")
            : i18n.tr("Prebuilt native app. No local compilation or automatic dependency installation.");
    }
    if (app.format && app.format !== "flatpak")
        return i18n.tr("This package format is not supported yet");
    const envError = appEnvironmentError(i18n, app);
    if (envError) return envError;
    if (app.busy) return appStage(i18n, app.stage);
    if (!app.statusKnown) return i18n.tr("Checking installation status…");
    if (app.backend === "flatpak-unavailable")
        return i18n.tr("The application is unavailable in the current trusted catalog. Select Check all updates to refresh the catalog.");
    if (app.backend === "flatpak-ready")
        return i18n.tr("Install a Flatpak bundle from the catalogued GitHub Release.");
    if (app.backend === "flatpak")
        return i18n.tr("Managed by Flatpak. Settings compares installed versions with the signed catalog; external Flatpak tools can remove the same installation.");
    if (app.installed && !app.managed)
        return i18n.tr("Installed outside Settings. Open is available; updates and removal stay with its installer.");
    if (app.available === false)
        return i18n.tr("No stable release is available yet");
    return i18n.tr("Builds from source; development dependencies are required");
}

export function appFailureText(i18n, app) {
    if (!app) return "";
    if (app.format === "native-bundle" && app.code === "NATIVE_QT_VERSION"
            && /^\d{1,3}\.\d{1,3}\.\d{1,3}$/.test(String(app.qtVersion || "")))
        return i18n.tr("Detected Qt %1. This app requires Qt 6.8 or later in the Qt 6 series. No dependencies were installed.").arg(app.qtVersion);
    if (app.format === "native-bundle" && (app.code === "PLAN_CHANGED" || app.code === "PLAN_REQUIRED"))
        return i18n.tr("Review the current native app plan before continuing.");
    if (app.code === "CATALOG_BUSY" || app.code === "FLATPAK_UNAVAILABLE") {
        const environmentError = appEnvironmentError(i18n, app);
        const busyMessage = appError(i18n, "CATALOG_BUSY");
        if (environmentError === busyMessage) return "";
        return appError(i18n, app.code);
    }
    const space = app.diskSpace || ({});
    if (app.code === "DISK_FULL" && Number(space.missingBytes) > 0) {
        const location = space.location === "download" ? i18n.tr("the download disk")
            : space.location === "installation" ? i18n.tr("the app installation disk") : i18n.tr("the disk");
        const missing = Number(space.missingBytes);
        const amount = missing < 1024 * 1024 * 1024
            ? Math.ceil(missing / (1024 * 1024)) + " MiB"
            : (Math.ceil(missing / (1024 * 1024 * 1024) * 10) / 10).toFixed(1) + " GiB";
        return i18n.tr("Not enough space. Free at least %1 on %2, then try again.").arg(amount).arg(location);
    }
    return appError(i18n, app.code);
}

export function appError(i18n, code) {
    switch (code) {
    case "WIDGET_IMPORT_INVALID": return i18n.tr("This archive does not contain a valid plugin. Choose another TGZ file.");
    case "WIDGET_IMPORT_ROLLED_BACK": return i18n.tr("The plugin import failed. Changes were rolled back.");
    case "WIDGET_IMPORT_ROLLBACK_FAILED": return i18n.tr("The plugin import failed. Check the installation before retrying.");
    case "WIDGET_IMPORT_CHANGED": return i18n.tr("The installed plugin changed. Select the archive again before importing.");
    case "CATALOG_CHANGED": return i18n.tr("The app source changed. Refresh and prepare a new installation plan.");
    case "RECEIPT_WRITE_FAILED": return i18n.tr("The app was deployed but its source record could not be saved. Check the log before retrying.");
    case "RELEASE_UNAVAILABLE": case "NO_RELEASE": return i18n.tr("No stable release is available yet");
    case "NETWORK_ERROR": case "TLS_ERROR": case "DOWNLOAD_FAILED": return i18n.tr("Network request failed. Check your connection and try again.");
    case "RATE_LIMITED": case "RATE_LIMIT": return i18n.tr("GitHub request limit reached. Try again later.");
    case "DEPENDENCY_UNSATISFIED": return i18n.tr("Install or update the dependencies listed below, then try again.");
    case "OPERATION_TIMEOUT": case "DOWNLOAD_TIMEOUT": case "NETWORK_TIMEOUT": case "TIMED_OUT": return i18n.tr("The operation timed out and was stopped. View the log before trying again.");
    case "CANCELLED": return i18n.tr("Operation cancelled");
    case "OPEN_FAILED": return i18n.tr("The app could not be opened. Check the installation and try again.");
    case "BUNDLE_KEY_MISSING": return i18n.tr("The application is unavailable in the current trusted catalog. Select Check all updates to refresh the catalog.");
    case "NATIVE_ARCH": return i18n.tr("No prebuilt native package is available for this processor.");
    case "NATIVE_QT_VERSION":
    case "NATIVE_ABI": return i18n.tr("This native app needs Linux with glibc 2.34 or later and Qt 6.8 or later.");
    case "NATIVE_NOEXEC": return i18n.tr("The user application directory does not permit running programs.");
    case "NATIVE_RUNTIME": return i18n.tr("A required shared library is missing or incompatible. No dependencies were installed.");
    case "NATIVE_QML": return i18n.tr("Required Qt Quick modules, desktop or image plugins are missing. No dependencies were installed.");
    case "NATIVE_MANIFEST": case "NATIVE_SIGNATURE": case "NATIVE_HASH": case "NATIVE_ARCHIVE": case "NATIVE_ELF": return i18n.tr("The native release or archive failed verification.");
    case "NATIVE_CONFLICT": return i18n.tr("The native installation has changed or conflicts with an existing file. Check its contents before retrying.");
    case "NATIVE_ORIGIN": case "NATIVE_DOWNGRADE": case "NATIVE_REPLACEMENT": return i18n.tr("The source, publisher or release no longer matches the installed version. Settings will not replace it.");
    case "NATIVE_DOWNLOAD": return i18n.tr("The native package could not be downloaded from its approved release.");
    case "NATIVE_IO": return i18n.tr("The native app could not be written to your applications directory.");
    case "NATIVE_SPACE": return i18n.tr("Not enough free space in your applications directory.");
    case "NATIVE_UNAVAILABLE": return i18n.tr("This native application is unavailable from its source.");
    case "NATIVE_CURRENT": return i18n.tr("Already running the approved version.");
    case "ARCH_UNAVAILABLE": return i18n.tr("No Flatpak bundle has been published for this architecture.");
    case "VERSION_CONFLICT": return i18n.tr("The signed release would downgrade or replace an existing version. Deployment was refused.");
    case "TEST_PACKAGE_NOT_NEWER": return i18n.tr("Import a newer test package to try an upgrade.");
    case "TEST_PACKAGE_VERSION_MISMATCH": return i18n.tr("The test package version does not match the bundle's AppStream version.");
    case "BUNDLE_METADATA_MISMATCH": return i18n.tr("The app package metadata does not match its signed release information. Installation stopped. Please wait for a corrected release.");
    case "BUNDLE_INSTALLED_SIZE_MISMATCH": return i18n.tr("The app package size does not match its signed release information. Installation stopped. Please wait for a corrected release.");
    case "INVALID_RELEASE": case "INTEGRITY_FAILED": case "UNTRUSTED_URL": case "RESPONSE_TOO_LARGE": return i18n.tr("The release metadata or bundle failed validation. Nothing was deployed.");
    case "CATALOG_BUSY": return i18n.tr("The app catalog is in use. Please try again in a moment.");
    case "FLATPAK_UNAVAILABLE": return i18n.tr("Flatpak could not confirm this app’s installation status. Check the installation and try again.");
    case "PLAN_REQUIRED": return i18n.tr("Review and confirm the Flatpak dependency plan before downloading.");
    case "RUNTIME_SOURCE_MISSING": return i18n.tr("Could not prepare the components needed for installation. Please try installing again.");
    case "RUNTIME_SETUP_FAILED": return i18n.tr("Could not prepare the components needed for installation. Please try installing again.");
    case "RUNTIME_SETUP_CONFLICT": return i18n.tr("An existing software source prevents automatic setup. Your source settings have not been changed. Contact support and include the log.");
    case "RUNTIME_PLAN_UNAVAILABLE": return i18n.tr("Installation has not started. The required runtime could not be resolved from the configured sources. Check the source and network connection, then try again.");
    case "PLAN_UNAVAILABLE": return i18n.tr("A complete Flatpak installation plan could not be prepared. Check the approved sources and try again.");
    case "PLAN_CHANGED": return i18n.tr("The Flatpak installation plan changed or expired. Prepare a fresh plan before continuing.");
    case "FLATPAK_NOT_INSTALLED": return i18n.tr("Flatpak is not installed or its command is not available. Install Flatpak using your system software manager, then check again.");
    case "WORKER_UNAVAILABLE": return i18n.tr("The app installation backend is missing or could not start. Install or repair the KOS Flatpak backend and its system dependencies, then check again.");
    case "WORKER_TIMEOUT": return i18n.tr("The optional Flatpak backend timed out. Installed state is unknown; recheck before retrying.");
    case "FLATPAK_TIMEOUT": return i18n.tr("The Flatpak operation exceeded its time limit. Cancellation was requested; the displayed installation state was queried again.");
    case "FLATPAK_UNTRUSTED": return i18n.tr("The app or runtime source does not match the approved publisher policy. No unapproved deployment was authorized.");
    case "FLATPAK_RUNTIME_MISSING": return i18n.tr("Could not download the required app components. Check your connection and try again.");
    case "SPACE_CHECK_FAILED": return i18n.tr("Available disk space could not be checked. Check that your storage is connected and writable, then try again.");
    case "DISK_FULL": return i18n.tr("There is not enough disk space. Free space and retry.");
    case "FLATPAK_FAILED": return i18n.tr("Flatpak could not complete the operation. View the log for details.");
    case "FLATPAK_INCOMPATIBLE": return i18n.tr("The installed Flatpak library cannot safely handle signed bundles. Update Flatpak and libflatpak before retrying. Nothing was deployed.");
    case "FLATPAK_EXTERNAL":
    case "EXTERNAL_INSTALL": case "EXTERNALLY_MANAGED": case "NOT_MANAGED": case "OWNERSHIP_CONFLICT": return i18n.tr("Installed outside Settings. Open is available; updates and removal stay with its installer.");
    case "APP_RUNNING": return i18n.tr("Close the app and its background helpers, then retry.");
    case "RECOVERY_REQUIRED": return i18n.tr("An interrupted program operation needs attention. Keep its ownership records and view the log.");
    case "BUSY": return i18n.tr("Another app installation is already running.");
    case "UNSUPPORTED_PLATFORM": return i18n.tr("Source installation is not supported on this platform.");
    case "RESULT_UNKNOWN": case "OUTPUT_LIMIT": return i18n.tr("Installation was interrupted or its result could not be confirmed. Check the log before retrying.");
    case "START_FAILED": return i18n.tr("The installer could not be started. Check that Python 3.9 or newer is installed.");
    case "PERMISSION_DENIED": return i18n.tr("The installation location is not writable. Run Settings as your normal desktop user.");
    case "INVALID_PACKAGE": return i18n.tr("The plugin package failed compatibility or integrity validation. Nothing was installed.");
    case "UNINSTALL_FAILED": return i18n.tr("The plugin could not be uninstalled.");
    case "ALREADY_INSTALLED": return i18n.tr("This plugin is already installed.");
    default: return i18n.tr("The operation failed. View the log for details.");
    }
}
