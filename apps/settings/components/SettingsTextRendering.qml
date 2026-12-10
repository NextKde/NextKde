import QtQuick
import Kos.Demo as Demo

Binding {
    id: policy
    property: "renderType"
    when: policy.target !== null
    value: typeof Demo.AppTheme.textRenderType === "function"
           ? Demo.AppTheme.textRenderType(policy.target) : Text.QtRendering
}
