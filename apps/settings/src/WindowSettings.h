#pragma once
#include <QObject>
#include <QJsonValue>
#include <QVariantMap>
#include <functional>

class WindowSettings : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantMap state READ state NOTIFY changed)
    Q_PROPERTY(bool animationBusy READ animationBusy NOTIFY changed)
    Q_PROPERTY(QString error READ error NOTIFY changed)
public:
    explicit WindowSettings(QObject *parent = nullptr);
    QVariantMap state() const;
    bool animationBusy() const { return m_animationBusy; }
    Q_INVOKABLE bool requestAnimation(const QString &kind, const QString &style);
    QString error() const { return m_error; }
    Q_INVOKABLE void refresh() { emit changed(); }
    Q_INVOKABLE bool setRadius(int radius);
    Q_INVOKABLE bool setSquareMaximized(bool enabled);
    Q_INVOKABLE bool setShadow(bool enabled);
    Q_INVOKABLE bool setTakeover(bool enabled);
    // Immersive window: the compositor samples each window's own client edge.
    Q_INVOKABLE bool setContentAdaptiveTitlebar(bool enabled);
    Q_INVOKABLE bool setContentAdaptivePanel(bool enabled);
    Q_INVOKABLE bool setAdaptivePanelSegments(int segments);
    Q_INVOKABLE bool setAdaptivePanelFps(int fps);
    bool setAnimation(const QString &kind, const QString &style);
    Q_INVOKABLE bool setButtonGlyphMode(const QString &mode);
    Q_INVOKABLE bool setButtonPosition(const QString &position);
    Q_INVOKABLE bool setButtonExclusion(const QString &appClass, bool excluded);
    Q_INVOKABLE bool setIndependentButtonBackground(bool enabled);
    Q_INVOKABLE bool setWindowButtonRuleMode(const QString &ruleId, const QString &mode);
    Q_INVOKABLE bool setWindowButtonRuleScopeToApp(const QString &ruleId);
    Q_INVOKABLE bool removeWindowButtonRule(const QString &ruleId);
    bool installDefaults();
    bool restoreAnimationDefaults();
signals:
    void changed();
private:
    bool patchAppearance(const QString &section, const QString &key, const QJsonValue &value);
    bool patchIntegration(const QString &key, const QJsonValue &value);
    bool patchButtonRules(const std::function<bool(QJsonArray &rules, bool &shouldWrite)> &mutator);
    QString m_error;
    bool m_animationBusy = false;
};
