#pragma once
#include <QObject>
#include <QJsonObject>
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
    // "off", "subtle", "medium" or "strong".
    Q_INVOKABLE bool setShadowLevel(const QString &level);
    Q_INVOKABLE bool setTakeover(bool enabled);
    bool setAnimation(const QString &kind, const QString &style);
    Q_INVOKABLE bool setButtonGlyphMode(const QString &mode);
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
    // A null value removes its key.
    bool patchAppearance(const QString &section, const QJsonObject &values);
    bool patchButtonRules(const std::function<bool(QJsonArray &rules, bool &shouldWrite)> &mutator);
    QString m_error;
    bool m_animationBusy = false;
};
