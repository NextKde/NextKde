// Why a desktop file action failed, as a text to translate. The services word
// their own messages in Chinese, whatever language the shell is set to.
const byCode = {
    "target-exists": "That name is already in use",
    "invalid-destination": "The target folder is not available",
    "invalid-desktop-file": "The launcher no longer exists",
    "busy": "Other file operations are still running. Try again later.",
    "open-with-unavailable": "The KDE dialog for choosing an application is not available",
    "desktop-output-unavailable": "That display is no longer connected",
    "desktop-entry-unavailable": "The file was moved or deleted",
    "disconnected": "Platform service is disconnected",
};

const byOperation = {
    "file.open": "Could not open the file",
    "file.open-kde": "Could not open the file",
    "file.launch": "Could not open the file",
    "file.set-default": "Could not change the default application",
    "file.create-folder": "Could not create the file or folder",
    "file.create-file": "Could not create the file or folder",
    "file.rename": "Could not rename the file",
    "file.transfer": "Some files could not be copied or moved",
    "file.trash": "Could not move the files to the Trash",
};

export function errorText(operation, error) {
    const code = String(error?.code ?? "");
    // KDE names the missing program here, in the language of the session.
    if (code === "application-launch-failed" && error.message)
        return error.message;
    return byCode[code] ?? byOperation[operation] ?? "Operation did not complete";
}
