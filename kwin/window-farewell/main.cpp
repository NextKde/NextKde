#include "windowfarewelleffect.h"

namespace KWin
{

KWIN_EFFECT_FACTORY_SUPPORTED_ENABLED(WindowFarewellEffect,
                                      "metadata.json",
                                      return WindowFarewellEffect::supported();,
                                      return false;)

} // namespace KWin

#include "main.moc"
