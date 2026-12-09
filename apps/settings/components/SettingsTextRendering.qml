import QtQuick
import Kos.Demo as Demo

Binding {
    id: policy
    property: "renderType"
    when: policy.target !== null && typeof Demo.AppTheme.textRenderType === "function"
    value: policy.when ? Demo.AppTheme.textRenderType(policy.target) : Text.QtRendering
}
