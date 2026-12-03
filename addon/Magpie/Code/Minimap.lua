-- The minimap button. Left-click opens the settings menu, right-click opens
-- the deals window, and dragging moves it around the minimap.

local _, ns = ...

local MinimapButton = {}
ns.MinimapButton = MinimapButton

local OUTSIDE = 12 -- how far the button's centre sits beyond the minimap's edge
local button

-- The distance from the minimap's centre to the button's centre. It follows
-- the minimap's real size, which differs between game versions and when the
-- minimap is resized, so the button always sits on the outer rim.
function MinimapButton.Radius()
    local width = Minimap and Minimap.GetWidth and Minimap:GetWidth()
    if type(width) ~= "number" or width <= 0 then width = 140 end
    return width / 2 + OUTSIDE
end

-- Where the button sits for an angle in degrees, as offsets from the
-- minimap's centre.
function MinimapButton.Offset(angle)
    local radians, radius = math.rad(angle), MinimapButton.Radius()
    return math.cos(radians) * radius, math.sin(radians) * radius
end

local function place()
    local x, y = MinimapButton.Offset(ns.settings.minimapAngle or 215)
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

-- Follows the cursor around the minimap while the button is dragged.
local function follow()
    local centreX, centreY = Minimap:GetCenter()
    local cursorX, cursorY = GetCursorPosition()
    local scale = Minimap:GetEffectiveScale()
    if not (centreX and cursorX and scale and scale > 0) then return end
    local angle = math.deg(math.atan2(cursorY / scale - centreY, cursorX / scale - centreX))
    ns.settings.minimapAngle = math.floor(angle + 0.5) % 360
    place()
end

local function build()
    button = CreateFrame("Button", "MagpieMinimapButton", Minimap)
    button:SetSize(32, 32)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel(8)

    local icon = button:CreateTexture(nil, "BACKGROUND")
    icon:SetTexture("Interface\\AddOns\\Magpie\\Media\\icon")
    -- The badge has its own gold ring, so it needs no border from the game.
    icon:SetSize(32, 32)
    icon:SetPoint("CENTER", button, "CENTER", 0, 0)

    button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button:RegisterForDrag("LeftButton")
    button:SetScript("OnClick", function(_, pressed)
        MinimapButton.Click(pressed)
    end)
    button:SetScript("OnDragStart", function() button:SetScript("OnUpdate", follow) end)
    button:SetScript("OnDragStop", function() button:SetScript("OnUpdate", nil) end)
    button:SetScript("OnEnter", function()
        if not GameTooltip then return end
        pcall(function()
            GameTooltip:SetOwner(button, "ANCHOR_LEFT")
            GameTooltip:AddLine("Magpie")
            GameTooltip:AddLine("Left-click: settings", 1, 1, 1)
            GameTooltip:AddLine("Right-click: deals window", 1, 1, 1)
            GameTooltip:AddLine("Drag: move this button", 1, 1, 1)
            GameTooltip:Show()
        end)
    end)
    button:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)
    place()
    -- Stay on the rim if the minimap changes size.
    if Minimap.HookScript then pcall(Minimap.HookScript, Minimap, "OnSizeChanged", place) end
end

function MinimapButton.Click(pressed)
    if pressed == "RightButton" then
        ns.UI.Toggle()
    else
        ns.Settings.Toggle()
    end
end

-- Shows or hides the button to match the setting. Safe to call any time.
function MinimapButton.Update()
    if not Minimap then return false end
    if not button then
        if not ns.settings.showMinimap then return false end
        local ok, problem = pcall(build)
        if not ok then
            button = nil
            ns.Print("could not add the minimap button (" .. tostring(problem) .. "). /magpie settings still works.")
            return false
        end
    end
    if ns.settings.showMinimap then button:Show() else button:Hide() end
    return ns.settings.showMinimap
end
