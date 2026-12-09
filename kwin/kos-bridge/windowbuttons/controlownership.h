#pragma once

namespace KOS
{

enum class ControlsOwner { Fallback, Client, Cooperative };

constexpr bool rememberClientControls(bool previouslyOwned, ControlsOwner owner, bool liveFrame)
{
    if (owner == ControlsOwner::Fallback && !liveFrame)
        return previouslyOwned;
    return owner == ControlsOwner::Client;
}

constexpr bool skipLegacyControls(ControlsOwner owner, bool animating, bool previouslyOwned)
{
    return owner == ControlsOwner::Client
        || (owner == ControlsOwner::Fallback && animating && previouslyOwned);
}

}
