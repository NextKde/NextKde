#include <fcitx/addonfactory.h>
#include <fcitx/addoninstance.h>
#include <fcitx/addonmanager.h>
#include <fcitx/candidatelist.h>
#include <fcitx/event.h>
#include <fcitx/inputcontext.h>
#include <fcitx/inputcontextmanager.h>
#include <fcitx/inputpanel.h>
#include <fcitx/instance.h>
#include <fcitx/userinterface.h>
#include <fcitx/userinterfacemanager.h>
#include <fcitx-utils/dbus/bus.h>
#include <fcitx-utils/capabilityflags.h>
#include <fcitx-utils/dbus/objectvtable.h>
#include <fcitx-utils/dbus/servicewatcher.h>
#include <fcitx-utils/handlertable.h>
#include <dbus_public.h>
#include <fcitx-utils/utf8.h>
#include <algorithm>
#include <iterator>
#include <cstdint>
#include <memory>
#include <stdexcept>
#include <string>
#include <type_traits>
#include <unordered_map>
#include <utility>
#include <vector>

namespace {
constexpr auto shellService = "org.nextkde.InputPanel";
constexpr auto adapterService = "org.nextkde.FcitxPanel";

fcitx::dbus::Bus *sessionBus(fcitx::Instance *instance) {
    auto *addon = instance->addonManager().addon("dbus", true);
    auto *bus = addon ? addon->call<fcitx::IDBusModule::bus>() : nullptr;
    if (!bus) throw std::runtime_error("NextKde input panel requires a session bus");
    return bus;
}

// These two accessors arrived after Fcitx5 5.1.19 (the version packaged by
// Ubuntu 26.04). Detect them at compile time so the panel also builds on older
// distributions; without overlayMessage() there is simply no overlay to show,
// and older textWithComment() always separated the comment with a space.
template<typename Panel>
auto overlayText(const Panel &panel, int) -> decltype(panel.overlayMessage()) {
    return panel.overlayMessage();
}
template<typename Panel>
fcitx::Text overlayText(const Panel &, long) {
    return {};
}

template<typename Candidate>
auto commentSeparator(const Candidate &candidate, int)
    -> decltype(candidate.spaceBetweenComment(), std::string()) {
    return candidate.spaceBetweenComment() ? std::string(" ") : std::string();
}
template<typename Candidate>
std::string commentSeparator(const Candidate &, long) {
    return " ";
}

using CandidateActionWire = fcitx::dbus::DBusStruct<int32_t, std::string, std::string, bool, bool, bool>;

// ActionableCandidateList arrived in Fcitx5 5.1.10; detect it at compile time
// so the adapter keeps building against older Fcitx5Core headers.
template<typename List>
auto actionableList(const List &list, int) -> decltype(list.toActionable()) {
    return list.toActionable();
}
template<typename List>
std::nullptr_t actionableList(const List &, long) {
    return nullptr;
}

template<typename Actionable>
std::vector<CandidateActionWire> queryCandidateActions(
    Actionable *actionable, const fcitx::CandidateWord &candidate) {
    std::vector<CandidateActionWire> result;
    if (!actionable || !actionable->hasAction(candidate)) return result;
    for (const auto &action : actionable->candidateActions(candidate)) {
        result.emplace_back(
            static_cast<int32_t>(action.id()),
            action.text(),
            action.icon(),
            action.isSeparator(),
            action.isCheckable(),
            action.isChecked());
    }
    return result;
}
std::vector<CandidateActionWire> queryCandidateActions(
    std::nullptr_t, const fcitx::CandidateWord &) {
    return {};
}

template<typename Actionable>
bool invokeCandidateAction(
    Actionable *actionable, const fcitx::CandidateWord &candidate, int32_t actionId) {
    if (!actionable || !actionable->hasAction(candidate)) return false;
    const auto actions = actionable->candidateActions(candidate);
    const bool valid = std::any_of(actions.begin(), actions.end(),
        [actionId](const auto &action) {
            return !action.isSeparator() && action.id() == actionId;
        });
    if (!valid) return false;
    actionable->triggerAction(candidate, actionId);
    return true;
}
bool invokeCandidateAction(std::nullptr_t, const fcitx::CandidateWord &, int32_t) {
    return false;
}

// This module leaves client input modules, engines, dictionaries and hotkeys
// alone. Only the input-panel callback changes while NextKde owns its lease.
class NextKdePanel final : public fcitx::AddonInstance,
                          public fcitx::dbus::ObjectVTable<NextKdePanel> {
public:
    explicit NextKdePanel(fcitx::Instance *instance)
        : instance_(instance), bus_(sessionBus(instance)),
          watcher_(*bus_) {
        bus_->addObjectVTable("/org/nextkde/FcitxPanel", "org.nextkde.FcitxPanel1", *this);
        registered_ = bus_->requestName(adapterService, fcitx::dbus::RequestNameFlag::None);
        ownerWatch_ = watcher_.watchService(shellService,
            [this](const auto &, const auto &, const std::string &owner) {
                revision_.clear();
                requested_ = !owner.empty();
                reconcile();
            });
        events_.push_back(instance_->watchEvent(fcitx::EventType::UIChanged,
            fcitx::EventWatcherPhase::Default, [this](fcitx::Event &) { reconcile(); }));
        events_.push_back(instance_->watchEvent(fcitx::EventType::InputContextUpdateUI,
            fcitx::EventWatcherPhase::Default, [this](fcitx::Event &event) {
                auto &update = static_cast<fcitx::InputContextUpdateUIEvent &>(event);
                if (update.component() == fcitx::UserInterfaceComponent::InputPanel) {
                    if (update.inputContext() == displayed_.get()) revision_.clear();
                    attach(update.inputContext());
                }
            }));
        events_.push_back(instance_->watchEvent(fcitx::EventType::FocusGroupFocusChanged,
            fcitx::EventWatcherPhase::Default, [this](fcitx::Event &event) {
                auto &focus = static_cast<fcitx::FocusGroupFocusChangedEvent &>(event);
                if (displayed_.get() == focus.oldFocus()) revision_.clear();
                if (!focus.newFocus() && displayed_.get() == focus.oldFocus() && active()) {
                    displayed_ = {};
                    signal("ShowAux", false);
                    signal("ShowPreedit", false);
                    signal("ShowLookupTable", false);
                    bus_->flush();
                }
            }));
        events_.push_back(instance_->watchEvent(fcitx::EventType::InputContextDestroyed,
            fcitx::EventWatcherPhase::Default, [this](fcitx::Event &event) {
                previous_.erase(static_cast<fcitx::InputContextEvent &>(event).inputContext());
            }));
    }

    ~NextKdePanel() override {
        ownerWatch_.reset();
        events_.clear();
        requested_ = false;
        reconcile();
        if (registered_) bus_->releaseName(adapterService);
    }

    uint32_t version() const {
        using Actionable = decltype(actionableList(std::declval<const fcitx::CandidateList &>(), 0));
        return std::is_pointer_v<Actionable> ? 5 : 3;
    }
    bool nativeUiAvailable() const {
        auto *ui = dynamic_cast<fcitx::UserInterface *>(
            instance_->addonManager().addon("classicui", true));
        return ui && ui->available();
    }
    bool active() const {
        return registered_ && requested_ && nativeUiAvailable()
            && instance_->userInterfaceManager().currentUI() == "kimpanel"
            && panelUI() && panelUI()->available();
    }
    uint32_t contextCount() const { return static_cast<uint32_t>(previous_.size()); }

    void selectCandidate(int32_t index) {
        auto *context = displayed_.get();
        if (!active() || !context) return;
        auto list = context->inputPanel().candidateList();
        if (!list) return;
        if (const auto *candidate = candidateAt(*list, index))
            candidate->select(context);
    }
    std::shared_ptr<fcitx::CandidateList> actionList(const std::string &revision) const {
        auto *context = displayed_.get();
        if (revision.empty() || revision != revision_ || !active() || !context || !context->hasFocus())
            return {};
        auto list = publishedList_.lock();
        if (list != context->inputPanel().candidateList()) return {};
        return list;
    }
    std::vector<CandidateActionWire> candidateActions(int32_t index, const std::string &revision) {
        auto list = actionList(revision);
        const auto *candidate = list ? candidateAt(*list, index) : nullptr;
        if (!candidate) return {};
        return queryCandidateActions(actionableList(*list, 0), *candidate);
    }
    bool triggerCandidateAction(int32_t index, int32_t actionId, const std::string &revision) {
        auto list = actionList(revision);
        const auto *candidate = list ? candidateAt(*list, index) : nullptr;
        if (!candidate) return false;
        return invokeCandidateAction(actionableList(*list, 0), *candidate, actionId);
    }
    void page(bool next) {
        auto *context = displayed_.get();
        if (!active() || !context) return;
        auto list = context->inputPanel().candidateList();
        auto *pageable = list ? list->toPageable() : nullptr;
        if (!pageable) return;
        if (next && pageable->hasNext()) pageable->next();
        else if (!next && pageable->hasPrev()) pageable->prev();
        else return;
        context->updateUserInterface(fcitx::UserInterfaceComponent::InputPanel);
    }
    void pageUp() { page(false); }
    void pageDown() { page(true); }

private:
    const fcitx::CandidateWord *candidateAt(const fcitx::CandidateList &list, int32_t index) const {
        if (index < 0) return nullptr;
        for (int i = 0; i < list.size(); ++i) {
            const auto &candidate = list.candidate(i);
            if (candidate.isPlaceHolder()) continue;
            if (index-- == 0) return &candidate;
        }
        return nullptr;
    }

    fcitx::UserInterface *panelUI() const {
        return dynamic_cast<fcitx::UserInterface *>(
            instance_->addonManager().addon("kimpanel", false));
    }

    struct PanelCallback {
        NextKdePanel *owner;
        void operator()(fcitx::InputContext *context) const { owner->paint(context); }
    };

    bool owns(const fcitx::CustomInputPanelCallback &callback) const {
        const auto *ours = callback.target<PanelCallback>();
        return ours && ours->owner == this;
    }

    void attach(fcitx::InputContext *context) {
        if (!active()) return;
        auto &panel = context->inputPanel();
        if (owns(panel.customInputPanelCallback())) return;
        // Engines may replace/reset their callback between updates. Remember
        // the latest one, never restore a stale callback over another owner's.
        previous_[context] = panel.customInputPanelCallback();
        panel.setCustomInputPanelCallback(PanelCallback{this});
    }

    void paint(fcitx::InputContext *context) {
        if (active()) {
            auto *ui = panelUI();
            if (ui && ui->available()) {
                // A toolkit may have sent its cursor before Kimpanel finished
                // discovering the panel's methods. Publish the current rect
                // before the table, including for client-side panel contexts.
                if (context->hasFocus()) {
                    const bool relative = context->capabilityFlags().test(fcitx::CapabilityFlag::RelativeRect);
                    auto spot = bus_->createMethodCall("org.kde.impanel", "/org/kde/impanel",
                        "org.kde.impanel2", relative ? "SetRelativeSpotRectV2" : "SetSpotRect");
                    const auto &rect = context->cursorRect();
                    spot << int32_t(rect.left()) << int32_t(rect.top())
                         << int32_t(rect.width()) << int32_t(rect.height());
                    if (relative) spot << context->scaleFactor();
                    spot.send();
                }
                publish(context);
                return;
            }
        }
        // A disappearing desktop lease must not strand a client without UI.
        restore(context);
        context->updateUserInterface(fcitx::UserInterfaceComponent::InputPanel);
    }

    template<typename... Args>
    void signal(const char *member, const Args &...args) {
        auto message = bus_->createSignal("/kimpanel", "org.kde.kimpanel.inputmethod", member);
        (message << ... << args);
        message.send();
    }

    void publish(fcitx::InputContext *context) {
        if (!context->hasFocus() && context != displayed_.get()
            && context != instance_->mostRecentInputContext()) return;
        // Kimpanel::update deliberately delegates Wayland/XWayland to Classic
        // UI on KDE. Publish the panel directly, keeping Classic UI loaded for
        // lease release rather than disabling/restarting the input engine.
        displayed_ = context->watch();
        auto &panel = context->inputPanel();
        const auto filter = [&](const fcitx::Text &text) {
            return instance_->outputFilter(context, text).toString();
        };
        const bool empty = panel.empty();
        const auto preedit = empty ? std::string() : filter(panel.preedit());
        auto aux = empty ? std::string() : filter(panel.auxUp());
        if (empty) {
            const auto overlay = overlayText(panel, 0);
            if (!overlay.empty()) aux = overlay.toString();
        }
        const auto down = empty ? std::string() : filter(panel.auxDown());
        signal("UpdatePreeditText", preedit, std::string());
        const auto byteCursor = panel.preedit().cursor();
        int32_t caret = 0;
        if (byteCursor >= 0 && static_cast<size_t>(byteCursor) <= preedit.size()) {
            const auto length = fcitx::utf8::lengthValidated(
                preedit.begin(), std::next(preedit.begin(), byteCursor));
            if (length != fcitx::utf8::INVALID_LENGTH) caret = static_cast<int32_t>(length);
        }
        signal("UpdatePreeditCaret", caret);
        signal("ShowPreedit", !preedit.empty());
        signal("UpdateAux", aux + down, std::string());
        signal("ShowAux", !aux.empty() || !down.empty());
        std::vector<std::string> labels, texts, attrs;
        bool prev = false, next = false;
        int32_t cursor = -1, layout = 0;
        auto list = empty ? nullptr : panel.candidateList();
        if (list) {
            for (int i = 0; i < list->size(); ++i) {
                const auto &candidate = list->candidate(i);
                if (candidate.isPlaceHolder()) continue;
                if (i == list->cursorIndex()) cursor = static_cast<int32_t>(texts.size());
                labels.push_back(filter(candidate.hasCustomLabel() ? candidate.customLabel() : list->label(i)));
                texts.push_back(filter(candidate.textWithComment(commentSeparator(candidate, 0))));
                attrs.emplace_back();
            }
            layout = static_cast<int32_t>(list->layoutHint());
            if (auto *pageable = list->toPageable()) {
                prev = pageable->hasPrev(); next = pageable->hasNext();
            }
        }
        // Carry the revision atomically with the table, keeping the Kimpanel signature intact.
        revision_.clear();
        publishedList_ = list;
        if (!attrs.empty() && version() >= 5) {
            revision_ = bus_->uniqueName() + "/" + std::to_string(++tableSerial_);
            attrs.front() = revision_;
        }
        auto table = bus_->createMethodCall("org.kde.impanel", "/org/kde/impanel",
            "org.kde.impanel2", "SetLookupTable");
        table << labels << texts << attrs << prev << next << cursor << layout;
        table.send();
        signal("ShowLookupTable", !texts.empty());
        bus_->flush();
    }

    void restore(fcitx::InputContext *context) {
        const auto entry = previous_.find(context);
        if (entry == previous_.end()) return;
        auto &panel = context->inputPanel();
        if (owns(panel.customInputPanelCallback()))
            panel.setCustomInputPanelCallback(entry->second);
        previous_.erase(entry);
    }

    void reconcile() {
        const bool enabled = active();
        instance_->inputContextManager().foreach([&](fcitx::InputContext *context) {
            if (enabled) attach(context);
            else restore(context);
            if (context->hasFocus())
                context->updateUserInterface(fcitx::UserInterfaceComponent::InputPanel);
            return true;
        });
    }

    FCITX_OBJECT_VTABLE_METHOD(version, "Version", "", "u");
    FCITX_OBJECT_VTABLE_METHOD(active, "Active", "", "b");
    FCITX_OBJECT_VTABLE_METHOD(nativeUiAvailable, "NativeUiAvailable", "", "b");
    FCITX_OBJECT_VTABLE_METHOD(contextCount, "ContextCount", "", "u");
    FCITX_OBJECT_VTABLE_METHOD(selectCandidate, "SelectCandidate", "i", "");
    FCITX_OBJECT_VTABLE_METHOD(candidateActions, "CandidateActions", "is", "a(issbbb)");
    FCITX_OBJECT_VTABLE_METHOD(triggerCandidateAction, "TriggerCandidateAction", "iis", "b");
    FCITX_OBJECT_VTABLE_METHOD(pageUp, "PageUp", "", "");
    FCITX_OBJECT_VTABLE_METHOD(pageDown, "PageDown", "", "");
    std::weak_ptr<fcitx::CandidateList> publishedList_;
    std::string revision_;
    uint64_t tableSerial_ = 0;
    fcitx::TrackableObjectReference<fcitx::InputContext> displayed_;
    fcitx::Instance *instance_;
    fcitx::dbus::Bus *bus_;
    fcitx::dbus::ServiceWatcher watcher_;
    std::unique_ptr<fcitx::dbus::ServiceWatcherEntry> ownerWatch_;
    std::vector<std::unique_ptr<fcitx::HandlerTableEntry<fcitx::EventHandler>>> events_;
    std::unordered_map<fcitx::InputContext *, fcitx::CustomInputPanelCallback> previous_;
    bool registered_ = false;
    bool requested_ = false;
};

class Factory final : public fcitx::AddonFactory {
    fcitx::AddonInstance *create(fcitx::AddonManager *manager) override {
        return new NextKdePanel(manager->instance());
    }
};
} // namespace

FCITX_ADDON_FACTORY(Factory);
