import assert from "node:assert/strict";
import { friendlyName, isInternalId, nameFromId, plainDescription } from "./TrayIdentity.mjs";

const id = "chrome_status_icon_1";
const qq = {id, tooltipTitle: "", title: ""};
const buddy = {id, tooltipTitle: "WorkBuddy", title: ""};
const gpt = {id, tooltipTitle: "ChatGPT", title: ""};
const apps = [qq, buddy, gpt];
const stale = {[id]: "QQ"};
assert.equal(friendlyName(buddy, stale, {}, apps), "WorkBuddy");
assert.equal(friendlyName(gpt, stale, {}, apps), "ChatGPT");
assert.equal(friendlyName(qq, stale, {}, apps), "QQ");
for (const title of ["WorkBuddy", "OneDrive", "RustDesk", "SPlayer Next", "微信"]) {
    assert.equal(friendlyName({id, tooltipTitle: title}, stale), title);
}
assert.equal(isInternalId("WorkBuddy"), false);
assert.equal(isInternalId("2cUW32wlKy"), true);
assert.equal(nameFromId("WorkBuddy_status_icon_1"), "WorkBuddy");
assert.equal(friendlyName({id: "WorkBuddy_status_icon_1"}, {WorkBuddy_status_icon_1: "QQ"}), "WorkBuddy");
assert.equal(friendlyName({id: "workbuddy"}, {workbuddy: "QQ"}), "workbuddy");
assert.equal(friendlyName(qq, stale, {}, [qq, {...qq}]), id,
    "two anonymous shared IDs cannot inherit one application's name");
assert.equal(friendlyName(qq, {}), id, "no daemon still has a stable fallback");
assert.equal(friendlyName(null), "");
assert.equal(plainDescription("Volume at 45%", "Audio"), "Volume at 45%");
assert.equal(plainDescription("<b>Wi-Fi</b><br/>Home &amp; Garden<br>\n 80&#37; &#x2191;"), "Wi-Fi\nHome & Garden\n80% \u2191");
assert.equal(plainDescription("<p>One</p><p>Two <img src=\"http://example.invalid/a.png\"/></p>"), "One\nTwo");
assert.equal(plainDescription("1 < 2 and 3 > 2"), "1 < 2 and 3 > 2", "a plain comparison is not a tag");
assert.equal(plainDescription("&amp;lt;b&amp;gt; &#0; &#9999999;"), "&lt;b&gt; &#0; &#9999999;", "entities are decoded once");
assert.equal(plainDescription(" ChatGPT ", "ChatGPT"), "", "a description repeating the name adds nothing");
for (const empty of [undefined, null, "", " <br/> "]) assert.equal(plainDescription(empty, "App"), "");
console.log("tray identity: shared Electron IDs, explicit labels and anonymous collisions passed");
