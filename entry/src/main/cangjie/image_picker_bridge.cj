package ohos_app_cangjie_entry

import ohos.ark_interop.*
import ohos.business_exception.BusinessException
import ohos.app.ability.ui_ability.*

var imageForgePickerRuntime: ?JSRuntime = None<JSRuntime>
var imageForgeAbilityContext: ?UIAbilityContext = None<UIAbilityContext>
var imageForgeLocalPickSeq: Int64 = 0

func imageForgeEnsurePickerRuntime(): ?JSRuntime {
    match (imageForgePickerRuntime) { case Some(rt) => return Some(rt); case None => () }
    try { let rt = JSRuntime(); imageForgePickerRuntime = Some(rt); return Some(rt) } catch (_: BusinessException) { return None<JSRuntime> }
}

func imageForgeInstallConsole(context: JSContext): Unit {
    try {
        let noop = context.function({ c: JSContext, _: JSCallInfo => c.undefined().toJSValue() })
        let console = context.object()
        console.setProperty("log", noop.toJSValue())
        console.setProperty("info", noop.toJSValue())
        console.setProperty("warn", noop.toJSValue())
        console.setProperty("error", noop.toJSValue())
        context.global.setProperty("console", console.toJSValue())
    } catch (_: BusinessException) {
        ()
    }
}

func imageForgeLocalExtFromUri(uri: String): String {
    let lower = uri.toAsciiLower()
    if (lower.contains(".png")) { return "png" }
    if (lower.contains(".webp")) { return "webp" }
    if (lower.contains(".jpeg")) { return "jpeg" }
    return "jpg"
}

func imageForgeNextLocalPickPath(filesDir: String, uri: String): String {
    imageForgeLocalPickSeq += 1
    let sep = if (filesDir.endsWith("/")) { "" } else { "/" }
    filesDir + sep + "ImageForge_local_pick_" + imageForgeLocalPickSeq.toString() + "." + imageForgeLocalExtFromUri(uri)
}

func imageForgeRequireSystemModule(context: JSContext, firstName: String, secondName: String, thirdName: String, fourthName: String): ?JSObject {
    try {
        var value = context.requireSystemNativeModule(firstName)
        if (value.isUndefined()) { value = context.requireSystemNativeModule(secondName) }
        if (value.isUndefined()) { value = context.requireSystemNativeModule(thirdName) }
        if (value.isUndefined()) { value = context.requireSystemNativeModule(fourthName) }
        if (value.isUndefined()) { return None<JSObject> }
        return Some(value.asObject())
    } catch (_: BusinessException) {
        return None<JSObject>
    }
}

func imageForgeCreatePicker(context: JSContext, module: JSObject, className: String): JSObject {
    let pickerClass = module.getProperty(className).asClass()
    match (imageForgeAbilityContext) {
        case Some(abilityContext) =>
            try { return pickerClass.new(abilityContext.toJSValue(context)).asObject() } catch (_: BusinessException) { () }
        case None => ()
    }
    pickerClass.new().asObject()
}

func imageForgeCopyPickedUri(context: JSContext, fsModule: JSObject, filesDir: String, srcUri: String, onSuccess: (String) -> Unit, onError: (String) -> Unit): Unit {
    var resultStep = "open picked image"
    try {
        let targetPath = imageForgeNextLocalPickPath(filesDir, srcUri)
        let fileValue = fsModule.callMethod("openSync", [context.string(srcUri).toJSValue(context), context.number(0).toJSValue()])
        let file = fileValue.asObject()
        let fd = file.getProperty("fd")
        resultStep = "copy picked image"
        fsModule.callMethod("copyFileSync", [fd, context.string(targetPath).toJSValue(context)])
        try { fsModule.callMethod("closeSync", [fileValue]) } catch (_: BusinessException) { () }
        runOnMainThread({ => onSuccess(targetPath) })
    } catch (e: BusinessException) {
        let message = e.message
        let failedStep = resultStep
        runOnMainThread({ => onError("Choose image failed at " + failedStep + ": " + message) })
    }
}

func imageForgeHandleDocumentPickResult(context: JSContext, fsModule: JSObject, filesDir: String, result: JSValue, onSuccess: (String) -> Unit, onError: (String) -> Unit): Unit {
    try {
        let uris = result.asArray()
        if (uris.size <= 0) { runOnMainThread({ => onError("No image selected") }); return }
        imageForgeCopyPickedUri(context, fsModule, filesDir, uris[0].toString(), onSuccess, onError)
    } catch (e: BusinessException) {
        let message = e.message
        runOnMainThread({ => onError("Choose image failed at read document picker result: " + message) })
    }
}

func imageForgeTryHandleDocumentPickResult(context: JSContext, fsModule: JSObject, filesDir: String, value: JSValue, onSuccess: (String) -> Unit, onError: (String) -> Unit): Bool {
    try {
        if (!value.isArray()) { return false }
        imageForgeHandleDocumentPickResult(context, fsModule, filesDir, value, onSuccess, onError)
        return true
    } catch (_: BusinessException) {
        return false
    }
}

func imageForgeErrorText(value: JSValue): String {
    try {
        if (value.isNumber()) { return "code " + value.asNumber().toFloat64().toString() }
        if (value.isString()) { return value.asString().toString() }
    } catch (_: BusinessException) {
        ()
    }
    "unknown error"
}

func imageForgePickOneLocalImage(filesDir: String, onSuccess: (String) -> Unit, onError: (String) -> Unit): Unit {
    if (filesDir.trimAscii().isEmpty()) { onError("App files directory is unavailable"); return }
    match (imageForgeEnsurePickerRuntime()) {
        case None => onError("ArkTS runtime initialization failed"); return
        case Some(rt) =>
            let context = rt.mainContext
            context.postJSTask({ =>
                var step = "load picker module"
                try {
                    imageForgeInstallConsole(context)
                    step = "load picker module"
                    let pickerModule = match (imageForgeRequireSystemModule(context, "file.picker", "ohos.file.picker", "file.photoAccessHelper", "ohos.file.photo_access_helper")) {
                        case Some(module) => module
                        case None =>
                            runOnMainThread({ => onError("Image picker failed at load picker module: system picker module is unavailable") })
                            return
                    }
                    step = "load fs module"
                    let fsModule = match (imageForgeRequireSystemModule(context, "file.fs", "ohos.file.fs", "fs", "ohos.file")) {
                        case Some(module) => module
                        case None =>
                            runOnMainThread({ => onError("Image picker failed at load fs module: system fs module is unavailable") })
                            return
                    }
                    step = "create DocumentViewPicker"
                    let picker = imageForgeCreatePicker(context, pickerModule, "DocumentViewPicker")
                    step = "open system file picker"
                    let callback = context.function({ _: JSContext, info: JSCallInfo =>
                        try {
                            var handled = false
                            var i: Int64 = 0
                            while (i < info.count) {
                                if (imageForgeTryHandleDocumentPickResult(context, fsModule, filesDir, info[i], onSuccess, onError)) {
                                    handled = true
                                    break
                                }
                                i += 1
                            }
                            if (!handled) {
                                if (info.count >= 1) {
                                    let first = info[0]
                                    if (first.isNumber() && first.asNumber().toFloat64() == 0.0) {
                                        runOnMainThread({ => onError("Choose image failed: picker returned success code but no file URI") })
                                    } else if (!first.isNull() && !first.isUndefined()) {
                                        let message = imageForgeErrorText(first)
                                        runOnMainThread({ => onError("Choose image failed: " + message) })
                                    } else {
                                        runOnMainThread({ => onError("Choose image failed: picker callback returned no result") })
                                    }
                                } else {
                                    runOnMainThread({ => onError("Choose image failed: picker callback returned no result") })
                                }
                            }
                        } catch (e: BusinessException) {
                            let message = e.message
                            runOnMainThread({ => onError("Choose image callback failed: " + message) })
                        }
                        context.undefined().toJSValue()
                    })
                    picker.callMethod("select", [callback.toJSValue()])
                } catch (e: BusinessException) { let message = e.message; let failedStep = step; runOnMainThread({ => onError("Image picker failed at " + failedStep + ": " + message) }) }
            })
    }
}
