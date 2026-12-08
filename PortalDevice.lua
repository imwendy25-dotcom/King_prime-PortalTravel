local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Lighting = game:GetService("Lighting")
local Debris = game:GetService("Debris")
local Workspace = game:GetService("Workspace")
local MarketplaceService = game:GetService("MarketplaceService")
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")

local player = Players.LocalPlayer
local env = (getgenv and getgenv()) or _G

if env.__PortalGunCleanup then
	pcall(env.__PortalGunCleanup)
end

local V = Vector3.new
local WHITE = Color3.new(1, 1, 1)
local RED = Color3.fromRGB(255, 35, 55)
local RED_HI = Color3.fromRGB(255, 110, 125)
local NAVY = Color3.fromRGB(20, 45, 150)
local NAVY_HI = Color3.fromRGB(75, 125, 255)

local ORANGE = RED_HI
local BLUE = NAVY_HI
local C = {
	dark = Color3.fromRGB(25, 26, 32),
}

---------------------------------------------------------------------
-- CONFIGURATION
---------------------------------------------------------------------

local CONFIG = {
	GunName = "Portal Device",

	ToolScale = 1,
	GauntletZ = 1.0,

	Range = 9999,
	BoltSpeed = 9999,
	FireDelay = 0.5,
	ChargeTime = 0.10,
	TeleportCooldown = 0.9,

	PortalHeight = 8,
	PortalWidthRatio = 1,   -- 1 = round portal (8 made a 64 stud wide hitbox)
	HitboxScale = 0.35,     -- walk-through size as a fraction of the portal (smaller = tighter)

	-- teleport points / players open a portal instead of instantly jumping
	PortalTeleport = true,   -- true = open a portal, false = instant jump like before
	PortalLifetime = 20,     -- seconds before an unused pair closes itself

	-- Falling from a great height: CLICK/TAP to open your SELECTED portal
	-- (A or B) under your feet and drop out of the OTHER placed portal.
	-- It also makes the TELEPORT points / PLAYERS portal open under you
	-- instead of in front while you fall.
	FallPortal = {
		Enabled = true,
		MinHeight = 35,
		FallSpeed = 30,
		Delay = 0.15,
		Cooldown = 2,
		Lifetime = 3,   -- seconds the falling portal stays open before it closes
	},

	-- How far past the portal edge you land (so you never land inside it).
	ExitGap = 3,

	-- "Pointer" = shoot where you click/tap. "Center" = shoot at screen center.
	AimMode = "Pointer",

	Grips = {
		R15 = { pos = Vector3.new(0, 0, 1.2), rot = Vector3.new(0, 0, 0) },
		R6  = { pos = Vector3.new(0, 0, 1.2), rot = Vector3.new(0, 0, 0) },
	},

	-----------------------------------------------------------------
	-- OUTERDIMENSIONAL (game travel panel)
	-----------------------------------------------------------------
	OuterDimensional = {
		SaveFile = "PortalDevice_GameTravel.json", -- recents + favorites (needs writefile, optional)
		MaxRecent = 15,
	},

	-----------------------------------------------------------------
	-- ANIMATIONS
	-- R6  = built-in procedural animations (no IDs needed)
	-- R15 = paste your own "rbxassetid://..." animation IDs (empty = skip)
	-----------------------------------------------------------------
	Animations = {
		R6 = {
			Enabled = true,
			Intensity = 1,     -- 0 = off, 1 = normal, 2 = extra wild
			ArmRaise = 0,      -- raise the arm if it hangs low (try 1.4)
			GunFX = true,      -- smooth equip / mode change + recoil on the gun itself (works on R15 too)
		},
		R15 = {
			Idle = "",      -- loops while the device is equipped
			Equip = "",     -- plays when you equip it
			Fire = "",      -- plays every shot
			Switch = "",    -- plays when you change mode
			Teleport = "",  -- plays when you go through a portal / teleport
		},
	},

	-- Backup ring on every portal. Hidden while your images load, and only
	-- fades in if the image IDs below fail to load.
	FallbackRing = true,

	-- Put your own "rbxassetid://..." sounds here (empty = built-in sounds)
	CustomSounds = {
		Charge = "", Fire = "", Impact = "", Open = "", Close = "",
		Teleport = "", Equip = "", Zap = "", Deny = "",
	},
}

local PORTAL_W = CONFIG.PortalHeight * CONFIG.PortalWidthRatio

local MODES = { "LINK", "BLINK" }

local state = {
	mode = 1,
	nextSlot = 1,
	manual = true,    -- always locked: shots only ever replace the slot picked in the HUD
	blinks = 0,       -- blink counter (drives the BLINK animation burst)
	lastBlink = 0,    -- distance of the last blink in studs
	armed = true,
	lastTeleport = 0,
	outerTab = false,  -- true while the OUTERDIMENSIONAL panel is open (interdimensional panel disabled)
}

---------------------------------------------------------------------
-- CLEANUP / SHARED STATE
---------------------------------------------------------------------

local connections = {}

local function bind(signal, callback)
	local connection = signal:Connect(callback)
	table.insert(connections, connection)
	return connection
end

local currentGun
local equipped = false
local portals = {}
local active = {}

local cycleMode
local clearPortals
local refreshUI
local toast
local applyTint
local warp
local burstAt
local playAnim
local openPortalTo
local openGatePortal
local playTeleportFire

local portalFolder = Instance.new("Folder")
portalFolder.Name = "CyberGauntletPortals"
portalFolder.Parent = Workspace

---------------------------------------------------------------------
-- SOUNDS
---------------------------------------------------------------------

local SOUND_IDS = {
	Charge   = { "rbxasset://sounds/electronicpingshort.wav", "rbxasset://sounds/bass.wav" },
	Fire     = { "rbxasset://sounds/impact_water.mp3", "rbxasset://sounds/snap.mp3" },
	Impact   = { "rbxasset://sounds/snap.mp3", "rbxasset://sounds/bass.wav" },
	Open     = { "rbxasset://sounds/impact_water.mp3", "rbxasset://sounds/electronicpingshort.wav", "rbxasset://sounds/bass.wav" },
	Close    = { "rbxasset://sounds/electronicpingshort.wav", "rbxasset://sounds/impact_water.mp3" },
	Teleport = { "rbxasset://sounds/electronicpingshort.wav", "rbxasset://sounds/bass.wav", "rbxasset://sounds/snap.mp3" },
	Equip    = { "rbxasset://sounds/switch.wav" },
	Zap      = { "rbxasset://sounds/electronicpingshort.wav" },
	Deny     = { "rbxasset://sounds/bass.wav", "rbxasset://sounds/button.wav" },
}

local function cue(name, parent)
	if not parent then return end

	local custom = CONFIG.CustomSounds[name]

	if custom and custom ~= "" then
		local sound = Instance.new("Sound")
		sound.SoundId = custom
		sound.Volume = 1
		sound.Parent = parent
		sound:Play()
		Debris:AddItem(sound, 8)
		return
	end

	local sounds = SOUND_IDS[name]
	if not sounds then return end

	for index, soundId in ipairs(sounds) do
		task.delay((index - 1) * 0.055, function()
			if not parent or not parent.Parent then return end

			local sound = Instance.new("Sound")
			sound.SoundId = soundId
			sound.Volume = 0.8
			sound.RollOffMaxDistance = 140
			sound.PlaybackSpeed = index == 1 and 1.4 or (index == 2 and 0.7 or 1)
			sound.Parent = parent
			sound:Play()

			Debris:AddItem(sound, 7)
		end)
	end
end

local function cueAt(name, position)
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Transparency = 1
	part.Size = V(0.2, 0.2, 0.2)
	part.Position = position
	part.Parent = Workspace

	cue(name, part)
	Debris:AddItem(part, 8)
end

local function startHum(parent)
	local sound = Instance.new("Sound")
	sound.SoundId = "rbxasset://sounds/bass.wav"
	sound.Volume = 0.2
	sound.PlaybackSpeed = 0.55
	sound.Looped = true
	sound.Parent = parent
	sound:Play()
	return sound
end

---------------------------------------------------------------------
-- UI  (cyberpunk HUD: slanted buttons, chamfered panels, corner
-- brackets, hazard stripes, segment bars)
---------------------------------------------------------------------

local function buildUI()
	local R     = Color3.fromRGB(235, 62, 56)
	local R_HI  = Color3.fromRGB(255, 128, 118)
	local R_MID = Color3.fromRGB(128, 34, 36)
	local R_DK  = Color3.fromRGB(58, 14, 18)
	local N     = NAVY_HI
	local N_DK  = Color3.fromRGB(12, 20, 56)
	local N_MID = Color3.fromRGB(40, 62, 140)
	local BG    = Color3.fromRGB(14, 15, 21)
	local DIM   = Color3.fromRGB(160, 120, 126)
	local DIM_N = Color3.fromRGB(120, 140, 190)

	local LEFT = Enum.TextXAlignment.Left
	local RIGHT = Enum.TextXAlignment.Right

	local FONT = Enum.Font.SciFi
	local TITLE = Enum.Font.SciFi
	pcall(function()
		TITLE = Enum.Font.Michroma
	end)

	-----------------------------------------------------------------
	-- drawing helpers
	-----------------------------------------------------------------

	local function make(class, props, parent)
		local obj = Instance.new(class)
		for key, value in pairs(props) do
			obj[key] = value
		end
		obj.Parent = parent
		return obj
	end

	local function rect(parent, x, y, w, h, color, transparency)
		return make("Frame", {
			Position = UDim2.fromOffset(x, y),
			Size = UDim2.fromOffset(w, h),
			BackgroundColor3 = color,
			BackgroundTransparency = transparency or 0,
			BorderSizePixel = 0,
		}, parent)
	end

	local function text(parent, str, size, color, x, y, w, h, align, font)
		return make("TextLabel", {
			Position = UDim2.fromOffset(x, y),
			Size = UDim2.fromOffset(w, h),
			BackgroundTransparency = 1,
			Font = font or FONT,
			TextSize = size,
			Text = str,
			TextColor3 = color,
			TextXAlignment = align or LEFT,
			TextTruncate = Enum.TextTruncate.AtEnd,
		}, parent)
	end

	local function stroke(parent, color, thickness, transparency)
		return make("UIStroke", {
			Color = color,
			Thickness = thickness or 1,
			Transparency = transparency or 0,
		}, parent)
	end

	local function recolor(parts, color)
		for _, part in ipairs(parts) do
			part.BackgroundColor3 = color
		end
	end

	-- thin rotated line (used for diagonals)
	local function diag(parent, cx, cy, len, thick, rotation, color)
		return make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(cx, cy),
			Size = UDim2.fromOffset(thick, len),
			Rotation = rotation,
			BackgroundColor3 = color,
			BorderSizePixel = 0,
		}, parent)
	end

	-- four corner brackets  [ ]
	local function brackets(parent, w, h, color, len, thick)
		len = len or 8
		thick = thick or 2

		local parts = {}

		local function add(x, y, pw, ph)
			table.insert(parts, rect(parent, x, y, pw, ph, color))
		end

		add(0, 0, len, thick)
		add(0, 0, thick, len)
		add(w - len, 0, len, thick)
		add(w - thick, 0, thick, len)
		add(0, h - thick, len, thick)
		add(0, h - len, thick, len)
		add(w - len, h - thick, len, thick)
		add(w - thick, h - len, thick, len)

		return parts
	end

	-- panel with cut top-left and bottom-right corners
	local function chamfer(parent, w, h, cut, color, thick, fill, fillT)
		local parts = {}

		if fill then
			local function f(x, y, fw, fh)
				rect(parent, x, y, fw, fh, fill, fillT).Active = true
			end

			f(cut - 1, 0, w - cut + 1, cut + 1)
			f(0, cut - 1, w, h - 2 * cut + 2)
			f(0, h - cut - 1, w - cut + 1, cut + 1)
		end

		local function add(x, y, pw, ph)
			table.insert(parts, rect(parent, x, y, pw, ph, color))
		end

		add(cut, 0, w - cut, thick)
		add(w - thick, 0, thick, h - cut)
		add(0, h - thick, w - cut, thick)
		add(0, cut, thick, h - cut)

		table.insert(parts, diag(parent, cut / 2, cut / 2, cut * 1.4143, thick, 45, color))
		table.insert(parts, diag(parent, w - cut / 2, h - cut / 2, cut * 1.4143, thick, 45, color))

		return parts
	end

	-- slanted parallelogram outline
	local function slantBox(parent, w, h, color, slant, thick)
		local holder = make("Frame", {
			Size = UDim2.fromOffset(w, h),
			BackgroundTransparency = 1,
		}, parent)

		local angle = math.deg(math.atan2(slant, h))
		local len = math.sqrt(h * h + slant * slant)
		local parts = {}

		local function seg(cx, cy, sw, sh, rotation)
			table.insert(parts, make("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromOffset(cx, cy),
				Size = UDim2.fromOffset(sw, sh),
				Rotation = rotation or 0,
				BackgroundColor3 = color,
				BorderSizePixel = 0,
			}, holder))
		end

		seg((w + slant) / 2, thick / 2, w - slant, thick)
		seg((w - slant) / 2, h - thick / 2, w - slant, thick)
		seg(slant / 2, h / 2, thick, len, angle)
		seg(w - slant / 2, h / 2, thick, len, angle)

		return holder, parts
	end

	-- diagonal warning stripes
	local function hazard(parent, x, y, w, h, stripe, bg)
		local holder = make("Frame", {
			Position = UDim2.fromOffset(x, y),
			Size = UDim2.fromOffset(w, h),
			BackgroundColor3 = bg,
			BorderSizePixel = 0,
			ClipsDescendants = true,
		}, parent)

		for i = -1, math.ceil(w / 9) + 1 do
			make("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromOffset(i * 9, h / 2),
				Size = UDim2.fromOffset(4, h * 2),
				Rotation = 35,
				BackgroundColor3 = stripe,
				BorderSizePixel = 0,
			}, holder)
		end

		return holder
	end

	local function segBar(parent, x, y, w, h, count)
		local segs = {}
		local gap = 2
		local sw = (w - gap * (count - 1)) / count

		for i = 1, count do
			segs[i] = rect(parent, x + (i - 1) * (sw + gap), y, sw, h, R_DK)
		end

		return segs
	end

	local function slantButton(parent, label, w, h, accent, dark, key, order)
		local holder = make("Frame", {
			LayoutOrder = order or 0,
			Size = UDim2.fromOffset(w, h),
			BackgroundTransparency = 1,
		}, parent)

		local slant = math.floor(h * 0.3)
		local fill = rect(holder, slant, 2, w - 2 * slant, h - 4, dark, 0.1)
		local _, parts = slantBox(holder, w, h, accent, slant, 1.5)

		local button = make("TextButton", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			AutoButtonColor = false,
			Font = FONT,
			TextSize = 12,
			TextColor3 = accent:Lerp(WHITE, 0.5),
			Text = label,
		}, holder)

		if key then
			make("TextLabel", {
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, -slant - 6, 0.5, 0),
				Size = UDim2.fromOffset(26, 14),
				BackgroundTransparency = 1,
				Font = FONT,
				TextSize = 10,
				Text = "[" .. key .. "]",
				TextColor3 = accent,
			}, button)
		end

		local hot = accent:Lerp(WHITE, 0.55)

		bind(button.MouseEnter, function()
			recolor(parts, hot)
			fill.BackgroundTransparency = 0
		end)

		bind(button.MouseLeave, function()
			recolor(parts, accent)
			fill.BackgroundTransparency = 0.1
		end)

		bind(button.Activated, function()
			recolor(parts, WHITE)
			task.delay(0.12, function()
				recolor(parts, accent)
			end)
		end)

		return holder, button
	end

	local function makeDraggable(handle, target)
		local dragging = false
		local dragStart
		local startPos

		bind(handle.InputBegan, function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch then
				dragging = true
				dragStart = input.Position
				startPos = target.Position

				local conn
				conn = input.Changed:Connect(function()
					if input.UserInputState == Enum.UserInputState.End then
						dragging = false
						conn:Disconnect()
					end
				end)
			end
		end)

		bind(UserInputService.InputChanged, function(input)
			if dragging and (
				input.UserInputType == Enum.UserInputType.MouseMovement
				or input.UserInputType == Enum.UserInputType.Touch
			) then
				local delta = input.Position - dragStart

				target.Position = UDim2.new(
					startPos.X.Scale, startPos.X.Offset + delta.X,
					startPos.Y.Scale, startPos.Y.Offset + delta.Y
				)
			end
		end)
	end

	local function getGuiParent()
		local ok, result = pcall(function()
			return gethui and gethui()
		end)

		if ok and result then
			return result
		end

		return player:WaitForChild("PlayerGui")
	end

	-----------------------------------------------------------------
	-- screen gui
	-----------------------------------------------------------------

	local gui = make("ScreenGui", {
		Name = "PortalDeviceUI",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 50,
	}, getGuiParent())

	-----------------------------------------------------------------
	-- toast  ( /// MESSAGE /// banner with hazard cap )
	-----------------------------------------------------------------

	local toastGroup = make("CanvasGroup", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.08, 0),
		Size = UDim2.fromOffset(320, 36),
		BackgroundTransparency = 1,
		GroupTransparency = 1,
		Visible = false,
	}, gui)

	rect(toastGroup, 10, 2, 300, 32, R_DK, 0.1)
	local toastHazard = hazard(toastGroup, 14, 5, 38, 26, R_DK, R)
	local toastText = text(toastGroup, "", 13, WHITE, 62, 0, 240, 36, LEFT)

	local toastId = 0
	local toastTween

	toast = function(message, color)
		toastId += 1
		local id = toastId

		color = color or R_HI

		if toastTween then
			toastTween:Cancel()
			toastTween = nil
		end

		toastText.Text = "/// " .. string.upper(tostring(message)) .. " ///"
		toastText.TextColor3 = color:Lerp(WHITE, 0.55)
		toastHazard.BackgroundColor3 = color
		toastGroup.Visible = true
		toastGroup.Position = UDim2.new(0.5, 0, 0.055, 0)
		toastGroup.GroupTransparency = 1

		toastTween = TweenService:Create(
			toastGroup,
			TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{
				GroupTransparency = 0,
				Position = UDim2.new(0.5, 0, 0.08, 0),
			}
		)

		toastTween:Play()

		task.delay(2.5, function()
			if id ~= toastId then
				return
			end

			if toastTween then
				toastTween:Cancel()
			end

			toastTween = TweenService:Create(
				toastGroup,
				TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
				{ GroupTransparency = 1 }
			)

			toastTween:Play()
			toastTween.Completed:Wait()

			if id == toastId then
				toastGroup.Visible = false
			end
		end)
	end

	-----------------------------------------------------------------
	-- dock = header (two tab buttons) + interdimensional panel + outerdimensional panel
	-- both panels are the same size and sit under the same header
	-----------------------------------------------------------------

	local PW, PH = 214, 342
	local HH = 32

	local dock = make("Frame", {
		Name = "Dock",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 8, 0.5, 0),
		Size = UDim2.fromOffset(PW, HH + 4 + PH),
		BackgroundTransparency = 1,
		Active = true,
		Visible = false,
	}, gui)

	local dockScale = make("UIScale", {}, dock)

	local header = make("Frame", {
		Name = "Header",
		Size = UDim2.fromOffset(PW, HH),
		BackgroundTransparency = 1,
	}, dock)

	rect(header, 0, 0, PW, HH, BG, 0.1)
	brackets(header, PW, HH, R, 8, 2)

	local tabMainHolder, tabMainBtn = slantButton(header, "INTERDIMENSIONAL", 104, 24, R, R_DK)
	tabMainHolder.Position = UDim2.fromOffset(4, 4)

	local tabGameHolder, tabGameBtn = slantButton(header, "OUTERDIMENSIONAL", 104, 24, N, N_DK)
	tabGameHolder.Position = UDim2.fromOffset(106, 4)

	local indMain = rect(header, 12, HH - 3, 88, 2, WHITE)
	local indGame = rect(header, 114, HH - 3, 88, 2, WHITE)

	-- long tab names: scale the text down to fit the button
	for _, tabBtn in ipairs({ tabMainBtn, tabGameBtn }) do
		tabBtn.TextScaled = true
		make("UITextSizeConstraint", { MaxTextSize = 12, MinTextSize = 6 }, tabBtn)
		make("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }, tabBtn)
	end

	makeDraggable(header, dock)

	-----------------------------------------------------------------
	-- interdimensional panel
	-----------------------------------------------------------------

	local panel = make("Frame", {
		Name = "Panel",
		Position = UDim2.fromOffset(0, HH + 4),
		Size = UDim2.fromOffset(PW, PH),
		BackgroundTransparency = 1,
		Active = true,
		Visible = true,
	}, dock)

	rect(panel, 0, 0, PW, PH, BG, 0.1)
	brackets(panel, PW, PH, R, 10, 2)

	local content = make("Frame", {
		Size = UDim2.fromOffset(PW, PH),
		BackgroundTransparency = 1,
	}, panel)

	make("UIPadding", {
		PaddingTop = UDim.new(0, 12),
		PaddingLeft = UDim.new(0, 12),
	}, content)

	make("UIListLayout", {
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, content)

	local function cell(h, order)
		return make("Frame", {
			LayoutOrder = order,
			Size = UDim2.fromOffset(190, h),
			BackgroundTransparency = 1,
		}, content)
	end

	-- header (drag handle)
	local head = cell(34, 0)
	text(head, "Interdimensional", 12, R, 0, 0, 190, 17, LEFT, TITLE)
	text(head, "PORTAL DEVICE", 9, DIM, 0, 17, 120, 11, LEFT)

	rect(head, 0, 32, 190, 1, R_MID)
	rect(head, 0, 31, 56, 3, R)

	makeDraggable(head, dock)

	-- info box
	local info = cell(46, 1)
	local infoLines = chamfer(info, 190, 46, 8, R, 1.5, N_DK, 0.25)
	text(info, "INFO", 9, N, 8, 3, 40, 10)
	local modeDesc = text(info, "", 9, DIM, 56, 3, 126, 10, RIGHT)
	local modeValue = text(info, "LINK", 16, R_HI, 10, 17, 170, 24, LEFT, TITLE)

	-- portal rings (LINK mode) / blink animation (BLINK mode)
	-- LINK : tap PORTAL A or PORTAL B to lock the next shots onto that one
	--        portal (the other stays open). Tap it again to go back to auto.
	-- BLINK: text-free animated blink drive display
	local ringRow = cell(48, 2)
	local slotUI = {}

	local linkRow = make("Frame", {
		Size = UDim2.fromOffset(190, 48),
		BackgroundTransparency = 1,
	}, ringRow)

	for index = 1, 2 do
		local x = (index - 1) * 96
		local c1 = index == 1 and R or N
		local c2 = index == 1 and R_DK or N_DK

		local ring = make("Frame", {
			Position = UDim2.fromOffset(x, 5),
			Size = UDim2.fromOffset(38, 38),
			BackgroundTransparency = 1,
		}, linkRow)

		make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, ring)

		local ringStroke = stroke(ring, R_MID, 5)

		local ringGrad = make("UIGradient", {
			Enabled = false,
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, c1),
				ColorSequenceKeypoint.new(0.499, c1),
				ColorSequenceKeypoint.new(0.5, c2),
				ColorSequenceKeypoint.new(1, c2),
			}),
		}, ringStroke)

		make("TextLabel", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Font = TITLE,
			TextSize = 12,
			Text = index == 1 and "A" or "B",
			TextColor3 = DIM,
		}, ring)

		local label = text(linkRow, index == 1 and "PORTAL A" or "PORTAL B", 9, DIM, x + 44, 12, 52, 10)
		local status = text(linkRow, "OFFLINE", 11, DIM, x + 44, 24, 52, 14)

		-- selection brackets (shows which portal the next shot goes to)
		local sel = make("Frame", {
			Position = UDim2.fromOffset(x - 3, 1),
			Size = UDim2.fromOffset(94, 46),
			BackgroundTransparency = 1,
			Visible = false,
		}, linkRow)

		local selParts = brackets(sel, 94, 46, c1, 7, 2)

		-- invisible tap area over the whole slot
		local pick = make("TextButton", {
			Position = UDim2.fromOffset(x - 3, 1),
			Size = UDim2.fromOffset(94, 46),
			BackgroundTransparency = 1,
			AutoButtonColor = false,
			Text = "",
			ZIndex = 5,
		}, linkRow)

		bind(pick.Activated, function()
			if MODES[state.mode] ~= "LINK" then return end

			local name = index == 1 and "A" or "B"

			state.nextSlot = index
			toast("PORTAL " .. name .. " SELECTED", c1)
		end)

		slotUI[index] = {
			stroke = ringStroke,
			grad = ringGrad,
			status = status,
			label = label,
			sel = sel,
			selParts = selParts,
			c1 = c1,
		}
	end

	local BLINK_CY = Color3.fromRGB(80, 225, 255)

	-- blink drive visual (no text, animation only)
	local blinkUI = {}
	local BX, BY = 95, 24

	blinkUI.holder = make("Frame", {
		Size = UDim2.fromOffset(190, 48),
		BackgroundTransparency = 1,
		ClipsDescendants = true,
		Visible = false,
	}, ringRow)

	local function arcGradient(s)
		return make("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0),
				NumberSequenceKeypoint.new(0.5, 0),
				NumberSequenceKeypoint.new(0.501, 1),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}, s)
	end

	local function ringFrame(size, thick, color, round)
		local f = make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(BX, BY),
			Size = UDim2.fromOffset(size, size),
			BackgroundTransparency = 1,
		}, blinkUI.holder)

		if round then
			make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, f)
		end

		return f, stroke(f, color, thick)
	end

	local r1, s1 = ringFrame(44, 3, BLINK_CY, true)
	local r2, s2 = ringFrame(32, 2, BLINK_CY:Lerp(WHITE, 0.45), true)
	local r3 = ringFrame(22, 2, BLINK_CY, false)
	local shock, shockStroke = ringFrame(20, 2, WHITE, true)
	shockStroke.Transparency = 1

	local g1 = arcGradient(s1)
	local g2 = arcGradient(s2)

	-- center core: a circle
	local core = make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(BX, BY),
		Size = UDim2.fromOffset(10, 10),
		Rotation = 0,
		BackgroundColor3 = BLINK_CY,
		BorderSizePixel = 0,
	}, blinkUI.holder)

	make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, core)

	local dots = {}
	for i = 1, 6 do
		dots[i] = make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(4, 4),
			BackgroundColor3 = BLINK_CY:Lerp(WHITE, 0.4),
			BorderSizePixel = 0,
		}, blinkUI.holder)
		make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, dots[i])
	end

	local streaks = {}
	for side = 1, 2 do
		streaks[side] = {}
		for i = 1, 6 do
			streaks[side][i] = make("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Size = UDim2.fromOffset(16, 2),
				BackgroundColor3 = BLINK_CY,
				BorderSizePixel = 0,
			}, blinkUI.holder)
		end
	end

	local segTop, segBottom = {}, {}
	for i = 1, 24 do
		local x = (i - 1) * 7.9 + 1
		segTop[i] = rect(blinkUI.holder, x, 0, 6, 2, BLINK_CY)
		segBottom[i] = rect(blinkUI.holder, x, 46, 6, 2, BLINK_CY)
	end

	blinkUI.flashAt = -10
	blinkUI.seen = 0

	function blinkUI.animate(t)
		-- a new blink triggers the burst
		if state.blinks ~= blinkUI.seen then
			blinkUI.seen = state.blinks
			blinkUI.flashAt = t
		end

		local since = t - blinkUI.flashAt
		local flash = math.clamp(1 - since / 0.6, 0, 1)
		local pulse = 0.5 + 0.5 * math.sin(t * 4)

		g1.Rotation = (t * 220) % 360
		g2.Rotation = (-t * 300) % 360
		r3.Rotation = (t * 120) % 360

		local coreSize = 10 + pulse * 4 + flash * 12
		core.Size = UDim2.fromOffset(coreSize, coreSize)
		core.BackgroundColor3 = BLINK_CY:Lerp(WHITE, flash)

		-- shockwave
		local a = math.clamp(since / 0.5, 0, 1)
		if a < 1 then
			local size = 20 + a * 170
			shock.Size = UDim2.fromOffset(size, size)
			shockStroke.Transparency = 1 - (1 - a) * 0.9
		else
			shockStroke.Transparency = 1
		end

		-- orbiting dots (front half brighter and bigger)
		for i, dot in ipairs(dots) do
			local ang = t * (2.5 + flash * 5) + i * math.pi / 3
			local depth = math.sin(ang)

			dot.Position = UDim2.fromOffset(
				BX + math.cos(ang) * (36 + flash * 30),
				BY + depth * (15 + flash * 6)
			)

			local size = 3 + (depth + 1) * 1.5
			dot.Size = UDim2.fromOffset(size, size)
			dot.BackgroundTransparency = math.clamp(0.5 - 0.45 * depth, 0, 0.95)
		end

		-- streaks flying in from both sides
		for side = 1, 2 do
			local dir = side == 1 and -1 or 1

			for i, bar in ipairs(streaks[side]) do
				local phase = (t * (1.1 + flash * 3) + i / 6 + side * 0.13) % 1

				bar.Position = UDim2.fromOffset(
					BX + dir * (96 - phase * 62),
					BY + (i - 3.5) * 6
				)
				bar.BackgroundTransparency = 1 - math.sin(phase * math.pi) * 0.9
			end
		end

		-- traveling wave on the top and bottom segment bars
		for i = 1, 24 do
			local wave = 0.5 + 0.5 * math.sin(t * 6 - i * 0.5)
			local tr = 1 - math.clamp(wave * 0.85 + flash * 0.3, 0, 1)

			segTop[i].BackgroundTransparency = tr
			segBottom[i].BackgroundTransparency = tr
		end
	end

	-- charge segments (colour follows the gun's charge cells)
	local chargeCell = cell(26, 3)
	local chargeTitle = text(chargeCell, "CHARGE", 9, R_HI, 0, 0, 80, 10)
	local chargeStatus = text(chargeCell, "READY", 9, R_HI, 90, 0, 100, 10, RIGHT)
	local chargeSegs = segBar(chargeCell, 0, 13, 190, 9, 14)

	-- buttons
	local _, modeBtn = slantButton(content, "SWITCH MODE", 190, 30, R, R_DK, "E", 5)
	local _, clearBtn = slantButton(content, "REMOVE PORTALS", 190, 30, R, R_DK, "F", 6)
	local _, pointsBtn = slantButton(content, "TELEPORT", 190, 30, N, N_DK, "G", 7)
	local _, playersBtn = slantButton(content, "PLAYERS", 190, 30, N, N_DK, "H", 8)

	bind(modeBtn.Activated, function()
		cycleMode()
	end)

	bind(clearBtn.Activated, function()
		clearPortals()
	end)

	-----------------------------------------------------------------
	-- OUTERDIMENSIONAL panel  (join other games)
	-- Same size as the main panel. Uses TeleportService from the client,
	-- so it works on Delta and other executors. Game info / search / server
	-- lists use the executor's request function (with fallbacks).
	-----------------------------------------------------------------

	local gpanel = make("Frame", {
		Name = "GamePanel",
		Position = UDim2.fromOffset(0, HH + 4),
		Size = UDim2.fromOffset(PW, PH),
		BackgroundTransparency = 1,
		Active = true,
		Visible = false,
	}, dock)

	rect(gpanel, 0, 0, PW, PH, BG, 0.1)
	brackets(gpanel, PW, PH, N, 10, 2)

	local gcontent = make("Frame", {
		Size = UDim2.fromOffset(PW, PH),
		BackgroundTransparency = 1,
	}, gpanel)

	make("UIPadding", {
		PaddingTop = UDim.new(0, 12),
		PaddingLeft = UDim.new(0, 12),
	}, gcontent)

	make("UIListLayout", {
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, gcontent)

	local function gcell(h, order)
		return make("Frame", {
			LayoutOrder = order,
			Size = UDim2.fromOffset(190, h),
			BackgroundTransparency = 1,
		}, gcontent)
	end

	-- header (drag handle)
	local ghead = gcell(34, 0)
	text(ghead, "Outerdimensional", 12, N, 0, 0, 190, 17, LEFT, TITLE)
	text(ghead, "OUTERDIMENSIONAL", 9, DIM_N, 0, 17, 150, 11, LEFT)
	rect(ghead, 0, 32, 190, 1, N_MID)
	rect(ghead, 0, 31, 56, 3, N)
	makeDraggable(ghead, dock)

	-----------------------------------------------------------------
	-- state, saves, helpers
	-----------------------------------------------------------------

	local GT = {
		target = nil,        -- { placeId, name, universeId, playing, maxPlayers, favs, visits, likes, loaded }
		tab = "RECENT",
		results = {},
		note = nil,
		busy = false,
		currentName = game.Name,
	}

	local SAVE_FILE = CONFIG.OuterDimensional.SaveFile
	local store = { recent = {}, favorites = {} }

	pcall(function()
		if isfile and readfile and isfile(SAVE_FILE) then
			local data = HttpService:JSONDecode(readfile(SAVE_FILE))

			if type(data) == "table" then
				if type(data.recent) == "table" then store.recent = data.recent end
				if type(data.favorites) == "table" then store.favorites = data.favorites end
			end
		end
	end)

	local function saveStore()
		pcall(function()
			if writefile then
				writefile(SAVE_FILE, HttpService:JSONEncode(store))
			end
		end)
	end

	local function findIn(list, placeId)
		for index, entry in ipairs(list) do
			if entry.placeId == placeId then
				return index
			end
		end
	end

	local function isFav(placeId)
		return findIn(store.favorites, placeId) ~= nil
	end

	local function addRecent(placeId, name)
		if not placeId or placeId == 0 then return end

		local index = findIn(store.recent, placeId)

		if index then
			table.remove(store.recent, index)
		end

		table.insert(store.recent, 1, {
			placeId = placeId,
			name = name or ("PLACE " .. tostring(placeId)),
			t = os.time(),
		})

		while #store.recent > CONFIG.OuterDimensional.MaxRecent do
			table.remove(store.recent)
		end

		saveStore()
	end

	local function toggleFav(placeId, name)
		local index = findIn(store.favorites, placeId)

		if index then
			table.remove(store.favorites, index)
			saveStore()
			return false
		end

		table.insert(store.favorites, 1, {
			placeId = placeId,
			name = name or ("PLACE " .. tostring(placeId)),
			t = os.time(),
		})

		saveStore()
		return true
	end

	local function short(n)
		n = tonumber(n)

		if not n then return "--" end

		if n >= 1e9 then
			return string.format("%.1fB", n / 1e9)
		elseif n >= 1e6 then
			return string.format("%.1fM", n / 1e6)
		elseif n >= 1e3 then
			return string.format("%.1fK", n / 1e3)
		end

		return tostring(math.floor(n))
	end

	local function timeAgo(stamp)
		if type(stamp) ~= "number" then return "" end

		local diff = math.max(os.time() - stamp, 0)

		if diff < 60 then return "NOW" end
		if diff < 3600 then return math.floor(diff / 60) .. "M AGO" end
		if diff < 86400 then return math.floor(diff / 3600) .. "H AGO" end

		return math.floor(diff / 86400) .. "D AGO"
	end

	-----------------------------------------------------------------
	-- http (executor request function, then fallbacks, then roproxy)
	-----------------------------------------------------------------

	local function isRobloxHost(url)
		return string.match(url, "^https?://[%w%.%-]*roblox%.com") ~= nil
	end

	local function rawGet(url)
		local requestFn

		pcall(function()
			requestFn = (syn and syn.request)
				or (http and http.request)
				or http_request
				or request
				or (fluxus and fluxus.request)
		end)

		if requestFn then
			local ok, res = pcall(requestFn, { Url = url, Method = "GET" })

			if ok and type(res) == "table" then
				local code = res.StatusCode or res.Status

				if type(res.Body) == "string" and res.Body ~= ""
					and res.Success ~= false and (code == nil or code == 200) then
					return res.Body
				end

				-- the request worked but the server said no: don't retry through
				-- game:HttpGet (that only prints "HTTP 404" errors in the console)
				return nil
			end
		end

		-- the game client can't HttpGet roblox.com links (it only logs a 404)
		if isRobloxHost(url) then
			return nil
		end

		local ok2, body2 = pcall(function()
			return game:HttpGet(url)
		end)

		if ok2 and type(body2) == "string" and body2 ~= "" then
			return body2
		end

		local ok3, body3 = pcall(function()
			return HttpService:GetAsync(url)
		end)

		if ok3 and type(body3) == "string" and body3 ~= "" then
			return body3
		end

		return nil
	end

	local function getJson(url)
		local proxied = url:gsub("^https://(%w+)%.roblox%.com", "https://%1.roproxy.com")
		local tries = { url }

		if proxied ~= url then
			table.insert(tries, proxied)
		end

		for _, address in ipairs(tries) do
			local body = rawGet(address)

			if body then
				local ok, data = pcall(function()
					return HttpService:JSONDecode(body)
				end)

				if ok and type(data) == "table" then
					return data
				end
			end
		end

		return nil
	end

	-- game info for a place id (name, players, server size, favorites, visits, likes)
	local function fetchInfo(placeId, callback)
		task.spawn(function()
			local info = {}
			local universe = getJson("https://apis.roblox.com/universes/v1/places/" .. tostring(placeId) .. "/universe")
			local universeId = universe and universe.universeId

			if universeId then
				info.universeId = universeId

				local games = getJson("https://games.roblox.com/v1/games?universeIds=" .. tostring(universeId))
				local data = games and games.data and games.data[1]

				if data then
					info.name = data.name
					info.playing = data.playing
					info.maxPlayers = data.maxPlayers
					info.visits = data.visits
					info.favs = data.favoritedCount
				end

				local votes = getJson("https://games.roblox.com/v1/games/votes?universeIds=" .. tostring(universeId))
				local vote = votes and votes.data and votes.data[1]

				if vote then
					local up = tonumber(vote.upVotes) or 0
					local down = tonumber(vote.downVotes) or 0

					if up + down > 0 then
						info.likes = math.floor(up / (up + down) * 100 + 0.5)
					end
				end
			end

			if not info.name then
				local ok, product = pcall(function()
					return MarketplaceService:GetProductInfo(placeId)
				end)

				if ok and type(product) == "table" then
					info.name = product.Name
				end
			end

			if info.name or info.universeId then
				callback(info)
			else
				callback(nil)
			end
		end)
	end

	local function searchGames(query, callback)
		task.spawn(function()
			local results = {}
			local encoded = HttpService:UrlEncode(query)

			local data = getJson(
				"https://apis.roblox.com/search-api/omni-search?searchQuery=" .. encoded
				.. "&sessionId=" .. HttpService:GenerateGUID(false) .. "&pageType=all"
			)

			if data and type(data.searchResults) == "table" then
				for _, group in ipairs(data.searchResults) do
					for _, item in ipairs(group.contents or {}) do
						if item.rootPlaceId and #results < 20 then
							table.insert(results, {
								placeId = item.rootPlaceId,
								name = item.name,
								stat = item.playerCount,
							})
						end
					end
				end
			end

			if #results == 0 then
				local alt = getJson("https://games.roblox.com/v1/games/list?model.keyword=" .. encoded .. "&model.maxRows=16")

				for _, item in ipairs((alt and alt.games) or {}) do
					if item.placeId then
						table.insert(results, {
							placeId = item.placeId,
							name = item.name,
							stat = item.playerCount,
						})
					end
				end
			end

			callback(results)
		end)
	end

	-- mode: SMALL (lowest population), PING (best ping), RANDOM
	local function pickServer(placeId, mode, callback)
		task.spawn(function()
			local data = getJson(
				"https://games.roblox.com/v1/games/" .. tostring(placeId) .. "/servers/Public?sortOrder=Asc&limit=100"
			)

			if not data then
				callback(nil, "SERVER LIST BLOCKED", true)
				return
			end

			local list = data.data

			if type(list) ~= "table" or #list == 0 then
				callback(nil, "NO SERVERS FOUND")
				return
			end

			local pool = {}

			for _, server in ipairs(list) do
				if server.id and server.playing and server.maxPlayers
					and server.playing < server.maxPlayers
					and not (placeId == game.PlaceId and server.id == game.JobId) then
					table.insert(pool, server)
				end
			end

			if #pool == 0 then
				callback(nil, "NO OPEN SERVERS")
				return
			end

			local pick

			if mode == "SMALL" then
				pick = pool[1]

				for _, server in ipairs(pool) do
					if server.playing < pick.playing then
						pick = server
					end
				end
			elseif mode == "PING" then
				for _, server in ipairs(pool) do
					if type(server.ping) == "number" and (not pick or server.ping < pick.ping) then
						pick = server
					end
				end

				pick = pick or pool[math.random(#pool)]
			else
				pick = pool[math.random(#pool)]
			end

			callback(pick)
		end)
	end

	-----------------------------------------------------------------
	-- target card (icon, name, players, server size, favs, visits)
	-----------------------------------------------------------------

	local gcard = gcell(54, 1)
	chamfer(gcard, 190, 54, 8, N, 1.5, N_DK, 0.25)

	text(gcard, "INFO", 9, N, 8, 3, 40, 10)
	local cardL2 = text(gcard, "ENTER A PLACE ID OR NAME", 9, DIM_N, 50, 3, 132, 10, RIGHT)
	local cardName = text(gcard, "NO TARGET", 12, N:Lerp(WHITE, 0.45), 10, 16, 132, 20, LEFT, TITLE)
	local cardL3 = text(gcard, "", 9, DIM_N, 10, 38, 172, 11)

	local favHolder = make("Frame", {
		Position = UDim2.fromOffset(148, 18),
		Size = UDim2.fromOffset(34, 16),
		BackgroundColor3 = N_MID,
		BorderSizePixel = 0,
	}, gcard)

	local favBtn = make("TextButton", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		AutoButtonColor = false,
		Font = FONT,
		TextSize = 9,
		Text = "FAV",
		TextColor3 = WHITE,
	}, favHolder)

	local rebuildList

	local function refreshCard()
		local t = GT.target

		if not t then
			cardName.Text = "NO TARGET"
			cardL2.Text = "ENTER A PLACE ID OR NAME"
			cardL3.Text = ""
			favHolder.BackgroundColor3 = N_MID
			favBtn.Text = "FAV"
			return
		end

		cardName.Text = string.upper(tostring(t.name or ("PLACE " .. tostring(t.placeId))))

		if t.loaded then
			cardL2.Text = string.format("PLAYING %s  SIZE %s", short(t.playing), t.maxPlayers and tostring(t.maxPlayers) or "--")
			cardL3.Text = string.format("FAV %s  LIKE %s  VISITS %s", short(t.favs), t.likes and (t.likes .. "%") or "--", short(t.visits))
		elseif t.loadFailed then
			cardL2.Text = "PLACE " .. tostring(t.placeId)
			cardL3.Text = "INFO UNAVAILABLE // JOIN STILL WORKS"
		else
			cardL2.Text = "PLACE " .. tostring(t.placeId)
			cardL3.Text = "LOADING INFO..."
		end

		local fav = isFav(t.placeId)

		favHolder.BackgroundColor3 = fav and R or N_MID
		favBtn.Text = fav and "FAVED" or "FAV"
	end

	local function selectTarget(placeId, name)
		placeId = tonumber(placeId)

		if not placeId then return end

		local t = { placeId = placeId, name = name }

		GT.target = t
		refreshCard()
		rebuildList()

		fetchInfo(placeId, function(info)
			if GT.target ~= t then return end

			if info then
				for key, value in pairs(info) do
					t[key] = value
				end

				t.loaded = true
			else
				t.loadFailed = true
			end

			refreshCard()
		end)
	end

	bind(favBtn.Activated, function()
		local t = GT.target

		if not t then
			toast("NO TARGET SELECTED", R_HI)
			return
		end

		local nowFav = toggleFav(t.placeId, t.name)

		toast(nowFav and "ADDED TO FAVORITES" or "REMOVED FROM FAVORITES", nowFav and R_HI or N)
		refreshCard()
		rebuildList()
	end)

	-----------------------------------------------------------------
	-- input (place id, roblox link or game name)
	-----------------------------------------------------------------

	local ginputCell = gcell(26, 2)
	rect(ginputCell, 0, 0, 190, 26, N_DK, 0.2)
	brackets(ginputCell, 190, 26, N, 5, 1.5)

	local input = make("TextBox", {
		Position = UDim2.fromOffset(8, 0),
		Size = UDim2.fromOffset(174, 26),
		BackgroundTransparency = 1,
		ClearTextOnFocus = false,
		Font = FONT,
		TextSize = 11,
		Text = "",
		PlaceholderText = "PLACE ID OR GAME NAME",
		PlaceholderColor3 = DIM_N,
		TextColor3 = WHITE,
		TextXAlignment = LEFT,
	}, ginputCell)

	-----------------------------------------------------------------
	-- joining
	-----------------------------------------------------------------

	local function doTeleport(placeId, jobId, name)
		addRecent(placeId, name)

		toast("JOINING " .. string.upper(tostring(name or placeId)), N)
		warp(N)

		task.delay(0.35, function()
			local ok, err = pcall(function()
				if jobId then
					TeleportService:TeleportToPlaceInstance(placeId, jobId, player)
				else
					TeleportService:Teleport(placeId, player)
				end
			end)

			if not ok then
				toast("TELEPORT FAILED", R_HI)
				warn("[Portal Device] teleport failed: " .. tostring(err))
			end
		end)
	end

	-- opens a portal in front of you; the game is joined when you walk into it
	local function teleportTo(placeId, jobId, name)
		if CONFIG.PortalTeleport and openGatePortal then
			local opened = openGatePortal(function()
				doTeleport(placeId, jobId, name)
			end, name or placeId)

			if opened then return end
		end

		doTeleport(placeId, jobId, name)
	end

	bind(TeleportService.TeleportInitFailed, function(_, result, message)
		toast("TELEPORT FAILED // " .. tostring(result), R_HI)

		if message and message ~= "" then
			warn("[Portal Device] " .. tostring(message))
		end
	end)

	local function resolveTarget()
		local q = input.Text:match("^%s*(.-)%s*$") or ""
		local id = q:match("^%d+$") or q:match("roblox%.com/games/(%d+)")

		-- a place id / link typed in the box wins over an older target
		if id and (not GT.target or tostring(GT.target.placeId) ~= id) then
			selectTarget(tonumber(id))
			return GT.target
		end

		if GT.target then
			return GT.target
		end

		toast("NO TARGET SELECTED", R_HI)
		return nil
	end

	local function joinGame()
		local t = resolveTarget()

		if not t then return end

		teleportTo(t.placeId, nil, t.name)
	end

	local row1 = gcell(28, 3)

	local _, joinBtn = slantButton(row1, "JOIN GAME", 190, 28, N, N_DK)

	bind(joinBtn.Activated, joinGame)

	-----------------------------------------------------------------
	-- view dropdown (FAVORITES / RECENT / SEARCHED / INFO) + list + server info
	-----------------------------------------------------------------

	local tabCell = gcell(22, 5)

	local TAB_ORDER = { "FAVS", "RECENT", "FIND", "INFO" }
	local TAB_LABEL = { FAVS = "FAVORITES", RECENT = "RECENT", FIND = "SEARCHED", INFO = "INFO" }
	local tabUI = {}
	local setGTab
	local setDrop
	local dropOpen = false

	rect(tabCell, 0, 0, 190, 22, N_DK, 0.1)
	rect(tabCell, 0, 20, 190, 2, N)
	text(tabCell, "VIEW", 9, DIM_N, 8, 0, 34, 20)

	local dropValue = text(tabCell, "RECENT", 11, WHITE, 44, 0, 120, 20)
	local dropArrow = text(tabCell, "V", 10, N, 0, 0, 182, 20, RIGHT)

	local dropBtn = make("TextButton", {
		Size = UDim2.fromOffset(190, 22),
		BackgroundTransparency = 1,
		AutoButtonColor = false,
		Text = "",
	}, tabCell)

	local listCell = gcell(130, 6)

	local listFrame = make("ScrollingFrame", {
		Size = UDim2.fromOffset(190, 130),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 3,
		ScrollBarImageColor3 = N,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
	}, listCell)

	make("UIListLayout", {
		Padding = UDim.new(0, 3),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, listFrame)

	-- server info view (same look as the INFO box on the gun panel)
	local infoView = make("Frame", {
		Size = UDim2.fromOffset(190, 130),
		BackgroundTransparency = 1,
		Visible = false,
	}, listCell)

	chamfer(infoView, 190, 130, 8, N, 1.5, N_DK, 0.25)

	text(infoView, "INFO", 9, N, 8, 3, 40, 10)
	local il4 = text(infoView, "PUBLIC   UP 00:00:00", 9, DIM_N, 50, 3, 132, 10, RIGHT)

	-- game icon
	rect(infoView, 9, 17, 50, 50, N)
	local ilIcon = make("ImageLabel", {
		Position = UDim2.fromOffset(10, 18),
		Size = UDim2.fromOffset(48, 48),
		BackgroundColor3 = N_DK,
		BorderSizePixel = 0,
		ScaleType = Enum.ScaleType.Crop,
		Image = "rbxthumb://type=GameIcon&id=" .. tostring(game.GameId) .. "&w=150&h=150",
	}, infoView)

	local il1 = text(infoView, "GAME", 11, N:Lerp(WHITE, 0.45), 66, 17, 116, 16, LEFT, TITLE)
	local il2 = text(infoView, "PLAYERS --", 10, WHITE, 66, 35, 116, 12)

	-- player count bar
	rect(infoView, 66, 49, 112, 4, N_DK)
	local ilFill = rect(infoView, 66, 49, 0, 4, N)

	local ilPing = text(infoView, "PING -- MS", 10, WHITE, 66, 56, 80, 12)

	-- signal bars (colour follows ping)
	local ilSig = {}
	for i = 1, 4 do
		ilSig[i] = rect(infoView, 150 + (i - 1) * 7, 68 - i * 3, 5, i * 3, N_DK)
	end

	rect(infoView, 10, 74, 170, 1, N_MID)

	local il3 = text(infoView, "PLACE --", 10, DIM_N, 10, 79, 170, 12)

	text(infoView, "SERVER ID", 8, N, 10, 95, 70, 10)
	text(infoView, "TAP TO COPY", 8, DIM_N, 90, 95, 80, 10, RIGHT)

	local il5 = make("TextButton", {
		Position = UDim2.fromOffset(10, 106),
		Size = UDim2.fromOffset(160, 14),
		BackgroundTransparency = 1,
		AutoButtonColor = false,
		Font = FONT,
		TextSize = 10,
		Text = "--",
		TextColor3 = WHITE,
		TextXAlignment = LEFT,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, infoView)

	-- dropdown options: replace the list area while the dropdown is open
	local optionsView = make("Frame", {
		Size = UDim2.fromOffset(190, 130),
		BackgroundTransparency = 1,
		Visible = false,
	}, listCell)

	chamfer(optionsView, 190, 130, 8, N, 1.5, N_DK, 0.25)

	for index, name in ipairs(TAB_ORDER) do
		local y = 10 + (index - 1) * 29

		local fill = rect(optionsView, 10, y, 170, 25, N_DK, 0.1)
		rect(optionsView, 10, y, 3, 25, N)

		local button = make("TextButton", {
			Position = UDim2.fromOffset(13, y),
			Size = UDim2.fromOffset(167, 25),
			BackgroundTransparency = 1,
			AutoButtonColor = false,
			Font = FONT,
			TextSize = 11,
			Text = "  " .. TAB_LABEL[name],
			TextColor3 = DIM_N,
			TextXAlignment = LEFT,
		}, optionsView)

		tabUI[name] = { fill = fill, button = button }
	end

	setDrop = function(open)
		dropOpen = open
		optionsView.Visible = open
		dropArrow.Text = open and "^" or "V"

		if open then
			listFrame.Visible = false
			infoView.Visible = false
		else
			rebuildList()
		end
	end

	bind(dropBtn.Activated, function()
		setDrop(not dropOpen)
	end)

	local nextInfo = 0

	local function updateGameInfo(t)
		if GT.tab ~= "INFO" or t < nextInfo then return end

		nextInfo = t + 0.5

		local ping = "--"
		local okPing, value = pcall(function()
			return player:GetNetworkPing()
		end)

		if okPing and type(value) == "number" then
			ping = tostring(math.floor(value * 1000 + 0.5))
		end

		local up = math.floor(Workspace.DistributedGameTime)
		local kind = game.PrivateServerId ~= "" and "PRIVATE" or "PUBLIC"
		local jobId = game.JobId ~= "" and game.JobId or "STUDIO / LOCAL"

		local count = #Players:GetPlayers()
		local maxPlayers = math.max(Players.MaxPlayers, 1)

		il1.Text = string.upper(tostring(GT.currentName or game.Name))
		il2.Text = string.format("PLAYERS %d/%d", count, Players.MaxPlayers)
		ilFill.Size = UDim2.fromOffset(112 * math.clamp(count / maxPlayers, 0, 1), 4)
		ilPing.Text = "PING " .. ping .. " MS"

		local pv = tonumber(ping)
		local bars = 0

		if pv then
			bars = pv < 60 and 4 or (pv < 110 and 3 or (pv < 180 and 2 or 1))
		end

		local sigColor = bars >= 3 and N or (bars == 2 and Color3.fromRGB(255, 200, 90) or R_HI)

		for index, bar in ipairs(ilSig) do
			bar.BackgroundColor3 = index <= bars and sigColor or N_DK
		end

		il3.Text = "PLACE " .. tostring(game.PlaceId)
		il4.Text = string.format("%s   UP %02d:%02d:%02d", kind, math.floor(up / 3600), math.floor(up / 60) % 60, up % 60)
		il5.Text = jobId
	end

	bind(il5.Activated, function()
		local copy = setclipboard or toclipboard or set_clipboard
		local jobId = game.JobId ~= "" and game.JobId or nil

		if not jobId then
			toast("NO SERVER ID", R_HI)
			return
		end

		if copy then
			local ok = pcall(copy, jobId)
			toast(ok and "SERVER ID COPIED" or "COPY FAILED", ok and N or R_HI)
		else
			toast("CLIPBOARD NOT SUPPORTED", R_HI)
		end
	end)

	local function clearRows()
		for _, child in ipairs(listFrame:GetChildren()) do
			if child:IsA("GuiObject") then
				child:Destroy()
			end
		end
	end

	local function addRow(order, entry, stat)
		local selected = GT.target and GT.target.placeId == entry.placeId

		local row = make("Frame", {
			LayoutOrder = order,
			Size = UDim2.fromOffset(172, 20),
			BackgroundColor3 = selected and N_MID or N_DK,
			BackgroundTransparency = 0.1,
			BorderSizePixel = 0,
		}, listFrame)

		rect(row, 0, 0, 3, 20, selected and WHITE or N)

		local pick = make("TextButton", {
			Position = UDim2.fromOffset(3, 0),
			Size = UDim2.fromOffset(118, 20),
			BackgroundTransparency = 1,
			AutoButtonColor = false,
			Font = FONT,
			TextSize = 10,
			Text = " " .. string.upper(tostring(entry.name or entry.placeId)),
			TextColor3 = WHITE,
			TextXAlignment = LEFT,
			TextTruncate = Enum.TextTruncate.AtEnd,
		}, row)

		text(row, stat or "", 8, DIM_N, 121, 0, 49, 20, RIGHT)

		pick.Activated:Connect(function()
			input.Text = tostring(entry.name or entry.placeId)
			selectTarget(entry.placeId, entry.name)
			toast("TARGET // " .. string.upper(tostring(entry.name or entry.placeId)), N)
		end)

	end

	rebuildList = function()
		clearRows()

		local tab = GT.tab

		infoView.Visible = tab == "INFO" and not dropOpen
		listFrame.Visible = tab ~= "INFO" and not dropOpen

		if tab == "INFO" then
			nextInfo = 0
			return
		end

		local entries
		local emptyText

		if tab == "RECENT" then
			entries = store.recent
			emptyText = "NO RECENT GAMES YET"
		elseif tab == "FAVS" then
			entries = store.favorites
			emptyText = "NO FAVORITES YET"
		else
			entries = GT.results
			emptyText = GT.note or "TYPE A NAME + ENTER TO SEARCH"
		end

		if #entries == 0 then
			make("TextLabel", {
				LayoutOrder = 1,
				Size = UDim2.fromOffset(172, 24),
				BackgroundTransparency = 1,
				Font = FONT,
				TextSize = 10,
				Text = emptyText,
				TextColor3 = DIM_N,
				TextWrapped = true,
			}, listFrame)

			return
		end

		for index, entry in ipairs(entries) do
			local stat = ""

			if tab == "RECENT" then
				stat = timeAgo(entry.t)
			elseif tab == "FIND" then
				stat = entry.stat and (short(entry.stat) .. " IN") or ""
			end

			addRow(index, entry, stat)
		end
	end

	setGTab = function(name)
		GT.tab = name
		dropValue.Text = TAB_LABEL[name] or name

		for tabName, ui in pairs(tabUI) do
			local on = tabName == name

			ui.fill.BackgroundColor3 = on and N_MID or N_DK
			ui.button.TextColor3 = on and WHITE or DIM_N
		end

		setDrop(false)
		rebuildList()
	end

	for name, ui in pairs(tabUI) do
		bind(ui.button.Activated, function()
			setGTab(name)
		end)
	end

	local function submitInput()
		local q = input.Text:match("^%s*(.-)%s*$") or ""

		if q == "" then return end

		local id = q:match("^%d+$") or q:match("roblox%.com/games/(%d+)")

		if id then
			selectTarget(tonumber(id))
			toast("TARGET SET // " .. id, N)
			return
		end

		GT.results = {}
		GT.note = "SEARCHING..."
		setGTab("FIND")

		searchGames(q, function(results)
			GT.results = results
			GT.note = #results == 0 and "NO RESULTS (SEARCH MAY BE BLOCKED)" or nil

			if GT.tab == "FIND" then
				rebuildList()
			end
		end)
	end

	bind(input.FocusLost, function(enterPressed)
		if enterPressed then
			submitInput()
		end
	end)

	-- the game you are in right now counts as a visited game
	task.spawn(function()
		local ok, product = pcall(function()
			return MarketplaceService:GetProductInfo(game.PlaceId)
		end)

		local name = (ok and type(product) == "table" and product.Name) or game.Name

		GT.currentName = name

		if game.PlaceId ~= 0 then
			addRecent(game.PlaceId, name)

			if GT.tab == "RECENT" then
				rebuildList()
			end
		end
	end)

	setGTab("RECENT")
	refreshCard()

	-----------------------------------------------------------------
	-- tab switching (header buttons)
	-----------------------------------------------------------------

	local currentTab = "INTERDIMENSIONAL"

	local function setTab(which)
		currentTab = which

		-- while OUTERDIMENSIONAL is open the interdimensional panel stays disabled
		state.outerTab = which == "OUTERDIMENSIONAL"

		panel.Visible = which == "INTERDIMENSIONAL"
		gpanel.Visible = which == "OUTERDIMENSIONAL"

		indMain.Visible = which == "INTERDIMENSIONAL"
		indGame.Visible = which == "OUTERDIMENSIONAL"
		indMain.BackgroundColor3 = R_HI
		indGame.BackgroundColor3 = N

		tabMainBtn.TextColor3 = which == "INTERDIMENSIONAL" and WHITE or R:Lerp(WHITE, 0.3)
		tabGameBtn.TextColor3 = which == "OUTERDIMENSIONAL" and WHITE or N:Lerp(WHITE, 0.3)

		local shown = which == "INTERDIMENSIONAL" and panel or gpanel

		shown.Position = UDim2.fromOffset(-18, HH + 4)

		TweenService:Create(
			shown,
			TweenInfo.new(0.24, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
			{ Position = UDim2.fromOffset(0, HH + 4) }
		):Play()

		if dropOpen then
			setDrop(false)
		end

		if which == "OUTERDIMENSIONAL" then
			nextInfo = 0
			rebuildList()
		end

		-- same gun + body switch animation the mode change uses
		if equipped and currentGun then
			if playAnim then
				playAnim("Switch")
			end

			cue("Equip", currentGun.handle)
			currentGun.boot()
		end
	end

	bind(tabMainBtn.Activated, function()
		setTab("INTERDIMENSIONAL")
	end)

	bind(tabGameBtn.Activated, function()
		setTab("OUTERDIMENSIONAL")
	end)

	setTab("INTERDIMENSIONAL")

	-----------------------------------------------------------------
	-- teleport window  (set points, jump to them)
	-----------------------------------------------------------------

	local WW, WH = 306, 272

	local window = make("Frame", {
		Name = "TeleportWindow",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(WW, WH),
		BackgroundTransparency = 1,
		Active = true,
		Visible = false,
	}, gui)

	local windowScale = make("UIScale", {}, window)

	-- the gun screen reads this to switch to SERVER INFO while the panel is open
	state.teleportWindow = window

	rect(window, 0, 0, WW, WH, BG, 0.06)
	brackets(window, WW, WH, R, 10, 2)

	local wHead = make("Frame", {
		Size = UDim2.fromOffset(WW, 38),
		BackgroundTransparency = 1,
	}, window)

	text(wHead, "TELEPORT", 11, R_HI, 16, 0, 220, 38, LEFT, TITLE)
	makeDraggable(wHead, window)

	rect(window, 14, 38, WW - 28, 1, R_MID)
	rect(window, 14, 37, 70, 3, R)

	-- close button
	local closeHolder = make("Frame", {
		Position = UDim2.fromOffset(WW - 42, 7),
		Size = UDim2.fromOffset(26, 24),
		BackgroundTransparency = 1,
	}, window)
	rect(closeHolder, 0, 0, 26, 24, R_DK, 0.2)
	brackets(closeHolder, 26, 24, R, 6, 1.5)

	local closeBtn = make("TextButton", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Font = FONT,
		TextSize = 14,
		Text = "X",
		TextColor3 = R_HI,
	}, closeHolder)

	local function windowButton(label, x, y, w, accent, dark)
		local holder, button = slantButton(window, label, w, 30, accent, dark)
		holder.Position = UDim2.fromOffset(x, y)
		return button
	end

	-- three save slots: SET TP / TP TO SET
	local setBtns = {}
	local tpBtns = {}

	for i = 1, 3 do
		local y = 50 + (i - 1) * 36
		setBtns[i] = windowButton("SET TP " .. i, 14, y, 128, R, R_DK)
		tpBtns[i] = windowButton("TP TO SET " .. i, 152, y, 140, N, N_DK)
	end

	rect(window, 14, 160, 278, 1, R_MID)

	local undoBtn = windowButton("UNDO TP", 14, 168, 128, N, N_DK)
	local clearPointsBtn = windowButton("CLEAR POINTS", 152, 168, 140, R, R_DK)
	local beaconBtn = windowButton("BEACONS: ON", 14, 204, 278, N, N_DK)

	rect(window, 14, 242, 278, 1, R_MID)
	local statusLabel = text(window, "", 10, N, 14, 249, 278, 14)

	local function setStatus(message, color)
		statusLabel.Text = "/// " .. tostring(message)
		statusLabel.TextColor3 = color or N
	end

	-----------------------------------------------------------------
	-- teleport logic
	-----------------------------------------------------------------

	local SLOT_COLORS = { RED, NAVY_HI, RED_HI }

	local slots = {}        -- saved CFrames
	local beacons = {}      -- world markers for saved slots
	local beaconsOn = true
	local undoCF

	local function getRoot()
		local character = player.Character
		return character and character:FindFirstChild("HumanoidRootPart")
	end

	local function jumpTo(cf, color)
		local root = getRoot()
		if not root then return false end

		color = color or N

		undoCF = root.CFrame

		burstAt(root.Position, color, 30)

		root.CFrame = cf
		root.AssemblyLinearVelocity = V(0, 0, 0)

		burstAt(cf.Position, color, 30)
		cueAt("Teleport", cf.Position)
		warp(color)

		return true
	end

	-- opens a portal pair instead of jumping (falls back to jumpTo if disabled)
	local function goTo(cf, color)
		if not CONFIG.PortalTeleport then
			return jumpTo(cf, color)
		end

		local root = getRoot()
		if not root then return false end

		undoCF = root.CFrame
		return openPortalTo(cf, color)
	end

	-- beacons ------------------------------------------------------

	local function removeBeacon(i)
		if beacons[i] then
			beacons[i].folder:Destroy()
			beacons[i] = nil
		end
	end

	local function makeBeacon(i, cf)
		removeBeacon(i)

		local color = SLOT_COLORS[i]
		local position = cf.Position

		local folder = Instance.new("Folder")
		folder.Name = "Beacon_" .. i

		local function part(size, transparency)
			local p = Instance.new("Part")
			p.Anchored = true
			p.CanCollide = false
			p.CanQuery = false
			p.CanTouch = false
			p.CastShadow = false
			p.Material = Enum.Material.Neon
			p.Color = color
			p.Size = size
			p.Transparency = transparency
			p.Parent = folder
			return p
		end

		local pillar = part(V(0.5, 7, 0.5), 0.5)
		pillar.Position = position + V(0, 1.5, 0)

		local ring = part(V(4, 0.25, 4), 0.2)
		ring.Position = position - V(0, 2.6, 0)

		local ring2 = part(V(2.4, 0.25, 2.4), 0.2)
		ring2.Position = position - V(0, 2.6, 0)

		local board = Instance.new("BillboardGui")
		board.Size = UDim2.fromOffset(110, 26)
		board.StudsOffset = V(0, 4.8, 0)
		board.AlwaysOnTop = true
		board.Adornee = pillar
		board.Parent = pillar

		local tag = Instance.new("TextLabel")
		tag.Size = UDim2.fromScale(1, 1)
		tag.BackgroundTransparency = 1
		tag.Font = FONT
		tag.TextSize = 16
		tag.Text = "TP POINT " .. i
		tag.TextColor3 = WHITE
		tag.TextStrokeTransparency = 0.4
		tag.TextStrokeColor3 = color
		tag.Parent = board

		folder.Parent = beaconsOn and portalFolder or nil

		beacons[i] = {
			folder = folder,
			pillar = pillar,
			ring = ring,
			ring2 = ring2,
			position = position,
		}
	end

	-- buttons -------------------------------------------------------

	for i = 1, 3 do
		bind(setBtns[i].Activated, function()
			local root = getRoot()
			if not root then return end

			slots[i] = root.CFrame
			makeBeacon(i, root.CFrame)

			burstAt(root.Position, SLOT_COLORS[i], 25)
			cueAt("Open", root.Position)

			toast("TP POINT " .. i .. " SAVED", SLOT_COLORS[i])
			setStatus("POINT " .. i .. " SET AT YOUR POSITION", N)
		end)

		bind(tpBtns[i].Activated, function()
			if not slots[i] then
				toast("NO POINT " .. i .. " SET", R_HI)
				setStatus("PRESS SET TP " .. i .. " FIRST", R_HI)
				return
			end

			if goTo(slots[i], SLOT_COLORS[i]) then
				toast("PORTAL OPENED // POINT " .. i, SLOT_COLORS[i])
			end
		end)
	end

	bind(undoBtn.Activated, function()
		if not undoCF then
			toast("NOTHING TO UNDO", R_HI)
			return
		end

		if goTo(undoCF, N) then
			toast("PORTAL OPENED // BACK", N)
		end
	end)

	bind(clearPointsBtn.Activated, function()
		for i = 1, 3 do
			slots[i] = nil
			removeBeacon(i)
		end

		toast("POINTS CLEARED", R_HI)
		setStatus("ALL SAVED POINTS REMOVED", R_HI)
	end)

	bind(beaconBtn.Activated, function()
		beaconsOn = not beaconsOn
		beaconBtn.Text = beaconsOn and "BEACONS: ON" or "BEACONS: OFF"

		for _, beacon in pairs(beacons) do
			beacon.folder.Parent = beaconsOn and portalFolder or nil
		end
	end)

	-- animate beacons -------------------------------------------------

	bind(RunService.Heartbeat, function()
		local now = os.clock()

		for index, beacon in pairs(beacons) do
			beacon.ring.CFrame = CFrame.new(beacon.ring.Position) * CFrame.Angles(0, now * 2, 0)
			beacon.ring2.CFrame = CFrame.new(beacon.ring2.Position) * CFrame.Angles(0, -now * 3, 0)
			beacon.pillar.Transparency = 0.45 + 0.15 * math.sin(now * 3 + index)
		end
	end)

	local function setWindowOpen(open)
		if open then
			local count = 0

			for i = 1, 3 do
				if slots[i] then
					count += 1
				end
			end

			setStatus(count .. " OF 3 POINTS SAVED", DIM)
		end

		window.Visible = open
	end

	bind(pointsBtn.Activated, function()
		setWindowOpen(not window.Visible)
	end)

	bind(closeBtn.Activated, function()
		setWindowOpen(false)
	end)

	-----------------------------------------------------------------
	-- players window  (tap a name to open a portal to that player)
	-----------------------------------------------------------------

	local PWW, PWH = 270, 300

	local pwin = make("Frame", {
		Name = "PlayersWindow",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 36, 0.5, 18),
		Size = UDim2.fromOffset(PWW, PWH),
		BackgroundTransparency = 1,
		Active = true,
		Visible = false,
	}, gui)

	local pwinScale = make("UIScale", {}, pwin)

	rect(pwin, 0, 0, PWW, PWH, BG, 0.06)
	brackets(pwin, PWW, PWH, R, 10, 2)

	local pHead = make("Frame", {
		Size = UDim2.fromOffset(PWW, 38),
		BackgroundTransparency = 1,
	}, pwin)

	text(pHead, "PLAYERS", 11, R_HI, 16, 0, 190, 38, LEFT, TITLE)
	makeDraggable(pHead, pwin)

	rect(pwin, 14, 38, PWW - 28, 1, R_MID)
	rect(pwin, 14, 37, 70, 3, R)

	local pCloseHolder = make("Frame", {
		Position = UDim2.fromOffset(PWW - 42, 7),
		Size = UDim2.fromOffset(26, 24),
		BackgroundTransparency = 1,
	}, pwin)
	rect(pCloseHolder, 0, 0, 26, 24, R_DK, 0.2)
	brackets(pCloseHolder, 26, 24, R, 6, 1.5)

	local pCloseBtn = make("TextButton", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Font = FONT,
		TextSize = 14,
		Text = "X",
		TextColor3 = R_HI,
	}, pCloseHolder)

	-- search box (type a name or display name to filter the list)
	local searchQuery = ""

	local searchHolder = make("Frame", {
		Position = UDim2.fromOffset(14, 46),
		Size = UDim2.fromOffset(PWW - 28, 26),
		BackgroundTransparency = 1,
	}, pwin)

	rect(searchHolder, 0, 0, PWW - 28, 26, N_DK, 0.2)
	brackets(searchHolder, PWW - 28, 26, N, 5, 1.5)

	local lens = make("Frame", {
		Position = UDim2.fromOffset(9, 6),
		Size = UDim2.fromOffset(10, 10),
		BackgroundTransparency = 1,
	}, searchHolder)
	make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, lens)
	stroke(lens, N, 2)

	local lensHandle = rect(searchHolder, 17, 16, 6, 2, N)
	lensHandle.Rotation = 45

	local searchBox = make("TextBox", {
		Position = UDim2.fromOffset(28, 0),
		Size = UDim2.fromOffset(PWW - 28 - 28 - 24, 26),
		BackgroundTransparency = 1,
		ClearTextOnFocus = false,
		Font = FONT,
		TextSize = 11,
		Text = "",
		PlaceholderText = "SEARCH PLAYERS",
		PlaceholderColor3 = DIM_N,
		TextColor3 = WHITE,
		TextXAlignment = LEFT,
	}, searchHolder)

	local searchClear = make("TextButton", {
		Position = UDim2.fromOffset(PWW - 28 - 24, 3),
		Size = UDim2.fromOffset(20, 20),
		BackgroundTransparency = 1,
		Font = FONT,
		TextSize = 12,
		Text = "X",
		TextColor3 = R_HI,
		Visible = false,
	}, searchHolder)

	local playerList = make("ScrollingFrame", {
		Position = UDim2.fromOffset(14, 78),
		Size = UDim2.fromOffset(PWW - 28, PWH - 78 - 34),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 3,
		ScrollBarImageColor3 = R,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
	}, pwin)

	make("UIListLayout", {
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, playerList)

	rect(pwin, 14, PWH - 28, PWW - 28, 1, R_MID)
	local pStatus = text(pwin, "", 10, N, 14, PWH - 22, PWW - 28, 14)

	local function setPStatus(message, color)
		pStatus.Text = "/// " .. tostring(message)
		pStatus.TextColor3 = color or N
	end

	local function teleportToPlayer(target)
		local character = target and target.Character
		local theirRoot = character and character:FindFirstChild("HumanoidRootPart")

		if not theirRoot then
			toast("PLAYER UNAVAILABLE", R_HI)
			setPStatus("THAT PLAYER HAS NO CHARACTER", R_HI)
			return
		end

		local look = V(theirRoot.CFrame.LookVector.X, 0, theirRoot.CFrame.LookVector.Z)

		if look.Magnitude < 0.01 then
			look = Vector3.zAxis
		end

		look = look.Unit

		-- destination: 4 studs behind them, facing the same way
		local position = theirRoot.Position - look * 4
		local destination = CFrame.lookAt(position, position + look)

		if goTo(destination, N) then
			toast("PORTAL OPENED // " .. string.upper(target.DisplayName), N)
			setPStatus("PORTAL TO " .. string.upper(target.DisplayName), N)
		end
	end

	local function rebuildPlayers()
		for _, child in ipairs(playerList:GetChildren()) do
			if child:IsA("Frame") then
				child:Destroy()
			end
		end

		local others = {}

		for _, other in ipairs(Players:GetPlayers()) do
			if other ~= player and other.Parent then
				table.insert(others, other)
			end
		end

		table.sort(others, function(a, b)
			return string.lower(a.DisplayName) < string.lower(b.DisplayName)
		end)

		-- search filter (matches display name or username)
		local total = #others

		if searchQuery ~= "" then
			local matches = {}

			for _, other in ipairs(others) do
				local dn = string.lower(other.DisplayName)
				local un = string.lower(other.Name)

				if string.find(dn, searchQuery, 1, true) or string.find(un, searchQuery, 1, true) then
					table.insert(matches, other)
				end
			end

			others = matches
		end

		for index, other in ipairs(others) do
			local _, button = slantButton(
				playerList,
				string.upper(other.DisplayName),
				232, 28, N, N_DK, nil, index
			)

			button.TextTruncate = Enum.TextTruncate.AtEnd

			bind(button.Activated, function()
				teleportToPlayer(other)
			end)
		end

		if total == 0 then
			setPStatus("NO OTHER PLAYERS IN SERVER", DIM)
		elseif searchQuery ~= "" then
			if #others == 0 then
				setPStatus("NO MATCH FOR " .. string.upper(searchQuery), R_HI)
			else
				setPStatus(#others .. " OF " .. total .. " MATCH", N)
			end
		else
			setPStatus(#others .. " PLAYER" .. (#others == 1 and "" or "S") .. " ONLINE", DIM)
		end
	end

	bind(searchBox:GetPropertyChangedSignal("Text"), function()
		searchQuery = string.lower((string.gsub(searchBox.Text, "^%s*(.-)%s*$", "%1")))
		searchClear.Visible = searchBox.Text ~= ""
		rebuildPlayers()
	end)

	bind(searchClear.Activated, function()
		searchBox.Text = ""
	end)

	local function setPlayersOpen(open)
		if open then
			rebuildPlayers()
		end

		pwin.Visible = open
	end

	bind(playersBtn.Activated, function()
		setPlayersOpen(not pwin.Visible)
	end)

	bind(pCloseBtn.Activated, function()
		setPlayersOpen(false)
	end)

	bind(Players.PlayerAdded, function()
		if pwin.Visible then
			task.delay(0.2, rebuildPlayers)
		end
	end)

	bind(Players.PlayerRemoving, function()
		if pwin.Visible then
			task.delay(0.2, rebuildPlayers)
		end
	end)

	-- keyboard shortcuts for the two windows
	bind(UserInputService.InputBegan, function(input, gameProcessed)
		if gameProcessed then return end
		if not equipped then return end
		if state.outerTab then return end

		if input.KeyCode == Enum.KeyCode.G then
			setWindowOpen(not window.Visible)
		elseif input.KeyCode == Enum.KeyCode.H then
			setPlayersOpen(not pwin.Visible)
		end
	end)

	-----------------------------------------------------------------
	-- crosshair  (lock-on brackets)
	-----------------------------------------------------------------

	local crosshair = make("Frame", {
		Name = "Crosshair",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(64, 64),
		BackgroundTransparency = 1,
		Visible = false,
	}, gui)

	local xhParts = brackets(crosshair, 64, 64, R_HI, 14, 2)
	table.insert(xhParts, rect(crosshair, 31, 25, 2, 14, R_HI))
	table.insert(xhParts, rect(crosshair, 25, 31, 14, 2, R_HI))

	-----------------------------------------------------------------
	-- scaling for small screens
	-----------------------------------------------------------------

	local function applyScale()
		local camera = Workspace.CurrentCamera
		if not camera then return end

		dockScale.Scale = math.clamp(camera.ViewportSize.Y / 480, 0.5, 1)
		windowScale.Scale = math.clamp(camera.ViewportSize.Y / 340, 0.45, 1)
		pwinScale.Scale = math.clamp(camera.ViewportSize.Y / 380, 0.5, 1)
	end

	applyScale()

	if Workspace.CurrentCamera then
		bind(Workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"), applyScale)
	end

	-----------------------------------------------------------------
	-- refresh + update loop
	-----------------------------------------------------------------

	local MODE_INFO = {
		LINK  = { desc = "A <> B PORTAL PAIR", color = R_HI, line = R },
		BLINK = { desc = "INSTANT JUMP", color = N, line = N },
	}

	refreshUI = function()
		local name = MODES[state.mode]
		local data = MODE_INFO[name]

		modeValue.Text = name
		modeValue.TextColor3 = data.color
		modeDesc.Text = data.desc
		recolor(infoLines, data.line)

		linkRow.Visible = name == "LINK"
		blinkUI.holder.Visible = name == "BLINK"
	end

	bind(RunService.RenderStepped, function()
		local t = os.clock()

		if dock.Visible and gpanel.Visible then
			updateGameInfo(t)

			if window.Visible then window.Visible = false end
			if pwin.Visible then pwin.Visible = false end
		end

		if dock.Visible and panel.Visible then
			local linkMode = MODES[state.mode] == "LINK"

			linkRow.Visible = linkMode
			blinkUI.holder.Visible = not linkMode

			if linkMode then
				for index = 1, 2 do
					local portal = portals[index]
					local ui = slotUI[index]
					local on = portal ~= nil and portal.alive == true

					ui.status.Text = on and "ACTIVE" or "OFFLINE"
					ui.status.TextColor3 = on and ui.c1:Lerp(WHITE, 0.4) or DIM
					ui.stroke.Color = on and WHITE or R_MID
					ui.grad.Enabled = on

					if on then
						ui.grad.Rotation = (t * 160 + index * 90) % 360
					end

					-- which slot the next shot goes to
					local picked = state.nextSlot == index

					ui.sel.Visible = picked
					recolor(ui.selParts, WHITE)

					if picked then
						ui.label.Text = "SELECTED"
						ui.label.TextColor3 = WHITE
					else
						ui.label.Text = index == 1 and "PORTAL A" or "PORTAL B"
						ui.label.TextColor3 = DIM
					end
				end
			else
				blinkUI.animate(t)
			end

			-- charge bar: same colour as the charge cells on the gun model
			local last = currentGun and currentGun.lastShot or -10
			local frac = math.clamp((t - last) / (CONFIG.FireDelay + 0.35), 0, 1)
			local lit = math.floor(frac * #chargeSegs + 0.001)

			local chargeColor = (currentGun and currentGun.fluidColor) or R
			local chargeOff = chargeColor:Lerp(BG, 0.85)

			for index, seg in ipairs(chargeSegs) do
				seg.BackgroundColor3 = index <= lit and chargeColor or chargeOff
			end

			chargeTitle.TextColor3 = chargeColor:Lerp(WHITE, 0.3)
			chargeStatus.TextColor3 = chargeColor:Lerp(WHITE, 0.3)
			chargeStatus.Text = frac >= 1 and "READY" or (math.floor(frac * 100) .. "%")
		end

		if crosshair.Visible then
			local tint = R_HI

			if MODES[state.mode] == "BLINK" or state.nextSlot == 2 then
				tint = N
			end

			recolor(xhParts, tint)
		end
	end)

	return {
		gui = gui,
		panel = dock,
		crosshair = crosshair,
		closeWindow = function()
			setWindowOpen(false)
			setPlayersOpen(false)
		end,
	}
end

local UI = buildUI()
local gui = UI.gui
local panel = UI.panel
local crosshair = UI.crosshair

---------------------------------------------------------------------
-- LIGHTING / TELEPORT EFFECTS
---------------------------------------------------------------------

local tintFx = Instance.new("ColorCorrectionEffect")
tintFx.Name = "PG_Tint"
tintFx.Parent = Lighting

local bloomFx = Instance.new("BloomEffect")
bloomFx.Name = "PG_Bloom"
bloomFx.Intensity = 0
bloomFx.Size = 20
bloomFx.Threshold = 0.9
bloomFx.Parent = Lighting

local blurFx = Instance.new("BlurEffect")
blurFx.Name = "PG_Blur"
blurFx.Size = 0
blurFx.Parent = Lighting

applyTint = function(on)
	TweenService:Create(tintFx, TweenInfo.new(0.6), {
		TintColor = on and Color3.fromRGB(220, 225, 255) or WHITE,
		Saturation = on and 0.12 or 0,
	}):Play()

	TweenService:Create(bloomFx, TweenInfo.new(0.6), {
		Intensity = on and 0.45 or 0,
	}):Play()
end

local function flash(color, transparency)
	local frame = Instance.new("Frame")
	frame.Size = UDim2.fromScale(1, 1)
	frame.BackgroundColor3 = color
	frame.BackgroundTransparency = transparency or 0.3
	frame.BorderSizePixel = 0
	frame.ZIndex = 100
	frame.Parent = gui

	TweenService:Create(frame, TweenInfo.new(0.45), { BackgroundTransparency = 1 }):Play()
	Debris:AddItem(frame, 0.55)
end

local fovBusy = false

local function fovWarp()
	if fovBusy then return end
	fovBusy = true

	task.spawn(function()
		local camera = Workspace.CurrentCamera

		if not camera then
			fovBusy = false
			return
		end

		local base = camera.FieldOfView

		local up = TweenService:Create(camera, TweenInfo.new(0.12), { FieldOfView = base + 25 })
		up:Play()
		up.Completed:Wait()

		local down = TweenService:Create(camera, TweenInfo.new(0.45), { FieldOfView = base })
		down:Play()
		down.Completed:Wait()

		fovBusy = false
	end)
end

function warp(color)
	flash(color, 0.3)
	fovWarp()

	if playAnim then
		playAnim("Teleport")
	end

	blurFx.Size = 18
	TweenService:Create(blurFx, TweenInfo.new(0.65), { Size = 0 }):Play()
end

function burstAt(position, color, count)
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Transparency = 1
	part.Size = V(0.2, 0.2, 0.2)
	part.Position = position
	part.Parent = Workspace

	local emitter = Instance.new("ParticleEmitter")
	emitter.Enabled = false
	emitter.Rate = 0
	emitter.Color = ColorSequence.new(color)
	emitter.LightEmission = 1
	emitter.Lifetime = NumberRange.new(0.35, 0.8)
	emitter.Speed = NumberRange.new(9, 22)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.6),
		NumberSequenceKeypoint.new(1, 0),
	})
	emitter.Parent = part
	emitter:Emit(count or 25)

	Debris:AddItem(part, 2)
end

---------------------------------------------------------------------
-- GUN BUILD  (simplified Rick-and-Morty-style portal gun)
---------------------------------------------------------------------

local function getCharacterScale(character)
	local ok, scale = pcall(function()
		return character:GetScale()
	end)

	if ok and type(scale) == "number" and scale > 0 then
		return scale
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local heightScale = humanoid and humanoid:FindFirstChild("BodyHeightScale")

	if heightScale and heightScale:IsA("NumberValue") then
		return heightScale.Value
	end

	return 1
end

local function buildGun()
	local character = player.Character
	local playerScale = character and getCharacterScale(character) or 1
	playerScale = math.clamp(playerScale, 0.5, 2.5)

	local TOOL_SCALE = CONFIG.ToolScale * playerScale
	local S = TOOL_SCALE

	local function scaleCF(cf)
		return CFrame.new(cf.Position * TOOL_SCALE) * cf.Rotation
	end

	local tool = Instance.new("Tool")
	tool.Name = CONFIG.GunName
	tool.ToolTip = "Portal Device"
	tool.RequiresHandle = true
	tool.CanBeDropped = false

	local rigHumanoid = character and character:FindFirstChildOfClass("Humanoid")
	local isR6 = rigHumanoid and rigHumanoid.RigType == Enum.HumanoidRigType.R6
	local gripData = isR6 and CONFIG.Grips.R6 or CONFIG.Grips.R15

	local baseGrip = CFrame.new(gripData.pos * playerScale)
		* CFrame.Angles(math.rad(gripData.rot.X), math.rad(gripData.rot.Y), math.rad(gripData.rot.Z))
	tool.Grip = baseGrip

	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = V(1, 1, 1)
	handle.Transparency = 1
	handle.CanCollide = false
	handle.Massless = true
	handle.Parent = tool

	local Block = Enum.PartType.Block
	local Cyl = Enum.PartType.Cylinder
	local Ball = Enum.PartType.Ball
	local Neon = Enum.Material.Neon
	local Metal = Enum.Material.Metal
	local Glass = Enum.Material.Glass

	-- spec.Class = "WedgePart" (etc) builds a non-Part class; those have no Shape
	local function add(spec)
		local part = Instance.new(spec.Class or "Part")
		part.Name = spec.Name

		if not spec.Class then
			part.Shape = spec.Shape or Block
		end

		part.Size = spec.Size * TOOL_SCALE
		part.Color = spec.Color or C.dark
		part.Material = spec.Material or Enum.Material.SmoothPlastic
		part.Transparency = spec.Transparency or 0
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.Massless = true
		part.CastShadow = false
		part.Parent = tool

		local weld = Instance.new("Weld")
		weld.Part0 = spec.Base or handle
		weld.Part1 = part
		weld.C0 = scaleCF(spec.Offset)
		weld.Parent = part

		return part, weld
	end

	-----------------------------------------------------------------
	-- palette
	-----------------------------------------------------------------

	local STEEL     = Color3.fromRGB(150, 158, 176)
	local STEEL_DK  = Color3.fromRGB(62, 67, 82)
	local GUNMETAL  = Color3.fromRGB(26, 28, 36)
	local CHROME    = Color3.fromRGB(208, 216, 232)
	local BLACK     = Color3.fromRGB(8, 9, 12)
	local ORB_RED   = Color3.fromRGB(255, 50, 75)
	local ORB_NAVY  = Color3.fromRGB(85, 135, 255)
	local ORB_CYAN  = Color3.fromRGB(80, 225, 255)
	local CELL_OFF  = Color3.fromRGB(24, 24, 30)
	local DIMTXT    = Color3.fromRGB(150, 130, 140)

	-- metal accents (replace the old neon glow strips)
	local METAL_RED  = Color3.fromRGB(170, 36, 48)
	local METAL_NAVY = Color3.fromRGB(44, 74, 170)
	local R_MID = Color3.fromRGB(128, 34, 36)

	local ALONG_Z = CFrame.Angles(0, math.rad(90), 0)
	local UPRIGHT = CFrame.Angles(0, 0, math.rad(90))

	-- modelled around the hand: origin = grip point, forward = -Z, up = +Y
	local HAND = CONFIG.GauntletZ + 0.2
	local gunBase = CFrame.new(0, 0, HAND)

	local hub, hubWeld = add({
		Name = "GunHub", Size = V(0.1, 0.1, 0.1), Offset = gunBase, Transparency = 1,
	})

	local function mk(base, name, size, offset, color, material, shape, transparency)
		return add({
			Name = name, Base = base, Size = size, Offset = offset,
			Color = color, Material = material, Shape = shape,
			Transparency = transparency,
		})
	end

	local function on(name, size, offset, color, material, shape, transparency)
		return mk(hub, name, size, offset, color, material, shape, transparency)
	end

	-----------------------------------------------------------------
	-- GRIP
	-----------------------------------------------------------------

	local gripCF = CFrame.new(0, -0.15, 0.1) * CFrame.Angles(math.rad(-12), 0, 0)

	on("Grip", V(0.4, 1.05, 0.46), gripCF, GUNMETAL, Metal)

	for i = 0, 4 do
		on("GripRidge", V(0.44, 0.05, 0.06), gripCF * CFrame.new(0, -0.38 + i * 0.17, -0.24), STEEL_DK, Metal)
	end

	on("GripCap", V(0.48, 0.1, 0.54), gripCF * CFrame.new(0, -0.56, 0), CHROME, Metal)
	on("GripStripe", V(0.1, 0.8, 0.02), gripCF * CFrame.new(0, 0, 0.24), METAL_RED, Metal)

	-----------------------------------------------------------------
	-- BODY (compact, angular armour)
	-----------------------------------------------------------------

	on("Body", V(0.74, 0.56, 1.3), CFrame.new(0, 0.48, -0.25), GUNMETAL, Metal)
	on("ArmorTop", V(0.6, 0.1, 1.1), CFrame.new(0, 0.8, -0.3), STEEL, Metal)
	on("ArmorBottom", V(0.62, 0.08, 1.1), CFrame.new(0, 0.16, -0.3), STEEL_DK, Metal)
	on("ArmorFront", V(0.78, 0.52, 0.1), CFrame.new(0, 0.5, -0.93) * CFrame.Angles(math.rad(-8), 0, 0), STEEL, Metal)
	on("PlateL", V(0.04, 0.42, 1.0), CFrame.new(-0.385, 0.48, -0.3), STEEL_DK, Metal)
	on("PlateR", V(0.04, 0.42, 1.0), CFrame.new(0.385, 0.48, -0.3), STEEL_DK, Metal)

	on("LineL", V(0.03, 0.03, 0.95), CFrame.new(-0.41, 0.72, -0.3), METAL_RED, Metal)
	on("LineR", V(0.03, 0.03, 0.95), CFrame.new(0.41, 0.72, -0.3), METAL_NAVY, Metal)

	-- chevrons (left) and vents (right)
	for i = 0, 4 do
		on("Chevron", V(0.03, 0.2, 0.06),
			CFrame.new(-0.41, 0.34, -0.75 + i * 0.16) * CFrame.Angles(math.rad(35), 0, 0),
			METAL_RED, Metal)
	end

	for i = 0, 3 do
		on("Vent", V(0.03, 0.05, 0.4), CFrame.new(0.41, 0.28 + i * 0.08, -0.6), BLACK, Metal)
	end

	-- bolts
	for _, pos in ipairs({ { 0.72, -0.8 }, { 0.26, -0.8 }, { 0.72, 0.2 }, { 0.26, 0.2 } }) do
		on("Bolt", V(0.07, 0.07, 0.07), CFrame.new(-0.41, pos[1], pos[2]), CHROME, Metal, Ball)
	end

	-- charge cells (left side)
	local cells = {}

	for i = 0, 5 do
		cells[i + 1] = on("Cell", V(0.03, 0.08, 0.12), CFrame.new(-0.41, 0.58, -0.8 + i * 0.16), CELL_OFF, Metal)
	end

	-- mode switch (right side): marker slides LINK <-> BLINK
	on("SwitchTrack", V(0.03, 0.08, 0.46), CFrame.new(0.41, 0.58, -0.3), BLACK, Metal)

	local marker, markerWeld = on("SwitchMarker", V(0.05, 0.11, 0.14), CFrame.new(0.42, 0.58, -0.45), CHROME, Metal)

	-- trigger + guard
	on("GuardFront", V(0.06, 0.3, 0.06), CFrame.new(0, 0.05, -0.6), STEEL_DK, Metal)
	on("GuardBottom", V(0.06, 0.06, 0.5), CFrame.new(0, -0.1, -0.35), STEEL_DK, Metal)

	local _, triggerWeld = on("Trigger", V(0.07, 0.26, 0.08), CFrame.new(0, 0.07, -0.3), GUNMETAL, Metal)

	-----------------------------------------------------------------
	-- SIMPLE NOSE (no long muzzle: flat armoured face + lens)
	-----------------------------------------------------------------

	on("LensRim", V(0.04, 0.5, 0.5), CFrame.new(0, 0.48, -0.99) * ALONG_Z, METAL_RED, Metal, Cyl)

	on("LensBezel", V(0.08, 0.42, 0.42), CFrame.new(0, 0.48, -1.0) * ALONG_Z, BLACK, Metal, Cyl)

	local lens = on("Lens", V(0.05, 0.3, 0.3), CFrame.new(0, 0.48, -1.045) * ALONG_Z, METAL_RED, Metal, Cyl)

	local muzzle = on("Muzzle", V(0.2, 0.2, 0.2), CFrame.new(0, 0.48, -1.1), WHITE, nil, nil, 1)

	local flashBall = on("MuzzleFlash", V(0.3, 0.3, 0.3), CFrame.new(0, 0.48, -1.12), WHITE, Neon, Ball, 1)

	local muzzleSparks = Instance.new("ParticleEmitter")
	muzzleSparks.Enabled = false
	muzzleSparks.Rate = 0
	muzzleSparks.LightEmission = 1
	muzzleSparks.Speed = NumberRange.new(8, 18)
	muzzleSparks.Lifetime = NumberRange.new(0.3, 0.7)
	muzzleSparks.SpreadAngle = Vector2.new(35, 35)
	muzzleSparks.Color = ColorSequence.new(ORB_RED, ORB_NAVY)
	muzzleSparks.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.35),
		NumberSequenceKeypoint.new(1, 0),
	})
	muzzleSparks.Parent = muzzle

	-----------------------------------------------------------------
	-- ORB TUBE (plain glass chamber with a block + rings inside)
	-----------------------------------------------------------------

	local TZ = -0.3        -- tube z
	local TY = 1.34        -- tube centre height

	on("TubeBase", V(0.14, 0.86, 0.86), CFrame.new(0, 0.9, TZ) * UPRIGHT, STEEL_DK, Metal, Cyl)

	on("Glass", V(0.9, 0.66, 0.66), CFrame.new(0, TY, TZ) * UPRIGHT,
		Color3.fromRGB(190, 225, 255), Glass, Cyl, 0.6)

	on("TubeCap", V(0.14, 0.8, 0.8), CFrame.new(0, 1.84, TZ) * UPRIGHT, STEEL_DK, Metal, Cyl)

	for i = 0, 5 do
		local a = math.rad(i * 60)
		on("Strut", V(0.04, 0.9, 0.04), CFrame.new(math.cos(a) * 0.35, TY, TZ + math.sin(a) * 0.35), CHROME, Metal)
	end

	-- the block "orb" (colour shows what the NEXT shot will be)
	local orbHub, orbHubWeld = on("OrbHub", V(0.1, 0.1, 0.1), CFrame.new(0, TY, TZ), WHITE, nil, nil, 1)

	local orb = mk(orbHub, "Orb", V(0.24, 0.24, 0.24), CFrame.new(), ORB_RED, Neon, Block)

	-- three square "halo" rings, each tilted differently and spinning its own way
	local rings = {}
	local RING_THICK = 0.035

	local function squareRing(half, tilt, speed, color)
		local hubPart, hubWeld = mk(orbHub, "RingHub", V(0.05, 0.05, 0.05), CFrame.new(), WHITE, nil, nil, 1)
		local len = half * 2 + RING_THICK
		local bars = {}

		for _, side in ipairs({ -1, 1 }) do
			table.insert(bars, (mk(hubPart, "RingBar", V(len, RING_THICK, RING_THICK), CFrame.new(0, 0, side * half), color, Metal)))
			table.insert(bars, (mk(hubPart, "RingBar", V(RING_THICK, RING_THICK, len), CFrame.new(side * half, 0, 0), color, Metal)))
		end

		table.insert(rings, {
			bars = bars,
			weld = hubWeld,
			tilt = tilt,
			speed = speed,
			angle = math.random() * math.pi * 2,
		})
	end

	squareRing(0.20, CFrame.new(), 2.4, ORB_RED)
	squareRing(0.22, CFrame.Angles(math.rad(60), 0, 0), -3.1, ORB_RED)
	squareRing(0.18, CFrame.Angles(0, 0, math.rad(-60)), 1.7, ORB_RED)

	local orbLight = Instance.new("PointLight")
	orbLight.Range = 16
	orbLight.Brightness = 1.5
	orbLight.Color = ORB_RED
	orbLight.Parent = orb

	-----------------------------------------------------------------
	-- INFO PANEL (tilted HUD on the rear, faces you)
	-----------------------------------------------------------------

	on("Rear", V(0.8, 0.6, 0.5), CFrame.new(0, 0.5, 0.62), GUNMETAL, Metal)

	local panelCF = CFrame.new(0, 1.0, 0.74) * CFrame.Angles(math.rad(-40), 0, 0)

	-- WEDGE STAND: a right-triangle wedge whose sloped face is exactly the
	-- panel's tilt (40 deg back), so the screen rests flat on it and the
	-- whole thing sits neatly on the rear block.
	-- (if it ever looks mirrored, change math.pi to 0 on the next line)
	add({
		Name = "PanelWedge", Class = "WedgePart", Base = hub,
		Size = V(0.7, 0.45, 0.41),
		Offset = CFrame.new(0, 0.93, 0.709) * CFrame.Angles(0, math.pi, 0),
		Color = STEEL, Material = Metal,
	})

	on("PanelBezel", V(1.0, 0.64, 0.04), panelCF, CHROME, Metal)
	on("PanelBack", V(0.94, 0.58, 0.05), panelCF * CFrame.new(0, 0, -0.01), BLACK, Metal)
	on("HingeL", V(0.1, 0.09, 0.09), panelCF * CFrame.new(-0.44, -0.3, 0), CHROME, Metal, Cyl)
	on("HingeR", V(0.1, 0.09, 0.09), panelCF * CFrame.new(0.44, -0.3, 0), CHROME, Metal, Cyl)
	on("PanelTrim", V(0.9, 0.03, 0.04), panelCF * CFrame.new(0, -0.34, 0.03), METAL_RED, Metal)

	local screen = on("Display", V(0.92, 0.56, 0.02), panelCF * CFrame.new(0, 0, 0.03), Color3.fromRGB(4, 6, 12))

	local ui = {}

	do
		local sg = Instance.new("SurfaceGui")
		sg.Name = "GunDisplay"
		sg.Face = Enum.NormalId.Back
		sg.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
		sg.CanvasSize = Vector2.new(360, 216)
		sg.LightInfluence = 0
		sg.Brightness = 1.8
		sg.Parent = screen

		local function box(parent, x, y, w, h, color, transparency)
			local f = Instance.new("Frame")
			f.Position = UDim2.fromOffset(x, y)
			f.Size = UDim2.fromOffset(w, h)
			f.BackgroundColor3 = color
			f.BackgroundTransparency = transparency or 0
			f.BorderSizePixel = 0
			f.Parent = parent
			return f
		end

		local function label(parent, str, size, color, x, y, w, h, align)
			local l = Instance.new("TextLabel")
			l.Position = UDim2.fromOffset(x, y)
			l.Size = UDim2.fromOffset(w, h)
			l.BackgroundTransparency = 1
			l.Font = Enum.Font.SciFi
			l.TextSize = size
			l.Text = str
			l.TextColor3 = color
			l.TextXAlignment = align or Enum.TextXAlignment.Left
			l.Parent = parent
			return l
		end

		local LEFT = Enum.TextXAlignment.Left
		local RIGHT = Enum.TextXAlignment.Right
		local CENTER = Enum.TextXAlignment.Center

		local root = box(sg, 0, 0, 360, 216, Color3.fromRGB(6, 8, 16))
		root.ClipsDescendants = true

		local grad = Instance.new("UIGradient")
		grad.Rotation = 90
		grad.Color = ColorSequence.new(Color3.fromRGB(22, 8, 16), Color3.fromRGB(6, 12, 34))
		grad.Parent = root

		for i = 1, 8 do
			box(root, 0, i * 27, 360, 1, ORB_NAVY, 0.9)
		end

		-- header (title + colour follow the page / mode)
		box(root, 0, 0, 360, 26, Color3.fromRGB(58, 14, 18))
		ui.headLine = box(root, 0, 25, 360, 2, RED)
		ui.title = label(root, "LINK MODE", 16, WHITE, 10, 4, 220, 18, LEFT)

		ui.bars = {}
		for i = 1, 4 do
			table.insert(ui.bars, box(root, 326 + i * 6, 20 - i * 3, 4, i * 3, RED_HI))
		end

		local function page()
			local f = box(root, 0, 0, 360, 216, WHITE, 1)
			f.ClipsDescendants = true
			return f
		end

		-------------------------------------------------------------
		-- MODE PAGE (follows LINK / BLINK)
		-------------------------------------------------------------
		ui.modePage = page()
		local mp = ui.modePage

		-- LINK: portal A / portal B cards
		ui.linkGroup = box(mp, 0, 0, 360, 140, WHITE, 1)
		ui.cards = {}

		for i = 1, 2 do
			local x = i == 1 and 10 or 184
			local card = {}

			card.bg = box(ui.linkGroup, x, 34, 166, 100, Color3.fromRGB(14, 18, 40), 0.1)
			card.bar = box(ui.linkGroup, x, 34, 166, 4, i == 1 and ORB_RED or ORB_NAVY)
			card.name = label(ui.linkGroup, i == 1 and "PORTAL A" or "PORTAL B", 16, WHITE, x + 10, 46, 146, 18, LEFT)
			card.status = label(ui.linkGroup, "OFFLINE", 14, DIMTXT, x + 10, 74, 146, 16, LEFT)
			card.tag = label(ui.linkGroup, "SELECTED", 12, WHITE, x + 10, 104, 146, 14, LEFT)
			card.tag.Visible = false

			ui.cards[i] = card
		end

		-- BLINK: last jump info
		ui.blinkGroup = box(mp, 0, 0, 360, 140, WHITE, 1)
		ui.blinkGroup.Visible = false
		box(ui.blinkGroup, 10, 34, 340, 100, Color3.fromRGB(14, 18, 40), 0.1)

		-- animation stage (same animation as the HUD blink UI)
		local BW, BH = 340, 100
		local BX, BY = BW / 2, BH / 2
		local stage = box(ui.blinkGroup, 10, 34, BW, BH, WHITE, 1)
		stage.ClipsDescendants = true

		local function abox(cx, cy, w, h, color, rot)
			local f = Instance.new("Frame")
			f.AnchorPoint = Vector2.new(0.5, 0.5)
			f.Position = UDim2.fromOffset(cx, cy)
			f.Size = UDim2.fromOffset(w, h)
			f.BackgroundColor3 = color
			f.BorderSizePixel = 0
			f.Rotation = rot or 0
			f.Parent = stage
			return f
		end

		local function round(f)
			local c = Instance.new("UICorner")
			c.CornerRadius = UDim.new(0.5, 0)
			c.Parent = f
		end

		local function ringFrame(size, thick, color, isRound)
			local f = Instance.new("Frame")
			f.AnchorPoint = Vector2.new(0.5, 0.5)
			f.Position = UDim2.fromOffset(BX, BY)
			f.Size = UDim2.fromOffset(size, size)
			f.BackgroundTransparency = 1
			f.Parent = stage

			if isRound then round(f) end

			local s = Instance.new("UIStroke")
			s.Color = color
			s.Thickness = thick
			s.Parent = f
			return f, s
		end

		local function arcGradient(s)
			local g = Instance.new("UIGradient")
			g.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0),
				NumberSequenceKeypoint.new(0.5, 0),
				NumberSequenceKeypoint.new(0.501, 1),
				NumberSequenceKeypoint.new(1, 1),
			})
			g.Parent = s
			return g
		end

		local CY = ORB_CYAN
		local _, s1 = ringFrame(92, 3, CY, true)
		local _, s2 = ringFrame(68, 2, CY:Lerp(WHITE, 0.45), true)
		local r3 = ringFrame(46, 2, CY, false)
		local shock, shockStroke = ringFrame(20, 2, WHITE, true)
		shockStroke.Transparency = 1

		local g1 = arcGradient(s1)
		local g2 = arcGradient(s2)

		-- NO core: the centre is a conduit from the panel (bottom) to the muzzle (top)
		local glow = abox(BX, BY, 8, BH, CY, 0)
		local beam = abox(BX, BY, 2, BH, CY, 0)

		local pulses = {}
		for i = 1, 5 do
			pulses[i] = abox(BX, BH, 7, 7, WHITE, 45)
		end

		local chevrons = {}
		for i = 1, 3 do
			chevrons[i] = {
				abox(BX - 5, BY, 10, 2, CY, 35),
				abox(BX + 5, BY, 10, 2, CY, -35),
			}
		end

		local topNode = abox(BX, 4, 26, 3, CY, 0)
		local botNode = abox(BX, BH - 4, 26, 3, CY, 0)
		local flare = abox(BX, 4, 8, 8, WHITE, 0)
		round(flare)

		local dots = {}
		for i = 1, 6 do
			dots[i] = abox(BX, BY, 4, 4, CY:Lerp(WHITE, 0.4), 0)
			round(dots[i])
		end

		local streaks = {}
		for side = 1, 2 do
			streaks[side] = {}
			for i = 1, 6 do
				streaks[side][i] = abox(BX, BY, 20, 2, CY, 0)
			end
		end

		local segTop, segBottom = {}, {}
		for i = 1, 24 do
			local x = (i - 0.5) * (BW / 24)
			segTop[i] = abox(x, 1, 9, 2, CY, 0)
			segBottom[i] = abox(x, BH - 1, 9, 2, CY, 0)
		end

		local tagTop = label(stage, "MUZZLE", 9, CY, BX + 18, 0, 80, 10, LEFT)
		local tagBot = label(stage, "PANEL", 9, CY, BX + 18, BH - 12, 80, 10, LEFT)

		ui.blinkDist = label(stage, "LAST 0 STUDS", 11, WHITE, 8, BH - 24, 120, 12, LEFT)
		ui.blinkCount = label(stage, "BLINKS 0", 11, DIMTXT, 8, BH - 38, 120, 12, LEFT)

		ui.blinkFlashAt = -10
		ui.blinkSeen = 0

		function ui.animBlink(t)
			if state.blinks ~= ui.blinkSeen then
				ui.blinkSeen = state.blinks
				ui.blinkFlashAt = t
			end

			local since = t - ui.blinkFlashAt
			local fl = math.clamp(1 - since / 0.6, 0, 1)

			g1.Rotation = (t * 220) % 360
			g2.Rotation = (-t * 300) % 360
			r3.Rotation = (t * 120) % 360

			-- shockwave
			local a = math.clamp(since / 0.5, 0, 1)
			if a < 1 then
				local size = 20 + a * 200
				shock.Size = UDim2.fromOffset(size, size)
				shockStroke.Transparency = 1 - (1 - a) * 0.9
			else
				shockStroke.Transparency = 1
			end

			-- conduit: panel -> muzzle
			beam.BackgroundTransparency = 0.55 - fl * 0.5
			beam.BackgroundColor3 = CY:Lerp(WHITE, fl)
			glow.BackgroundTransparency = 0.9 - fl * 0.5

			for i, p in ipairs(pulses) do
				local phase = (t * (0.7 + fl * 2.2) + i / #pulses) % 1
				p.Position = UDim2.fromOffset(BX, BH - phase * BH)
				local sz = 5 + fl * 4
				p.Size = UDim2.fromOffset(sz, sz)
				p.BackgroundTransparency = 1 - math.sin(phase * math.pi) * 0.95
			end

			for i, pair in ipairs(chevrons) do
				local phase = (t * 0.9 + i / #chevrons) % 1
				local y = BH - phase * BH
				local tr = 1 - math.sin(phase * math.pi) * 0.85
				for k, c in ipairs(pair) do
					c.Position = UDim2.fromOffset(BX + (k == 1 and -5 or 5), y)
					c.BackgroundTransparency = tr
				end
			end

			topNode.BackgroundColor3 = CY:Lerp(WHITE, fl)
			botNode.BackgroundColor3 = CY:Lerp(WHITE, fl * 0.5)
			local fsz = 6 + fl * 26 + (0.5 + 0.5 * math.sin(t * 8)) * 2
			flare.Size = UDim2.fromOffset(fsz, fsz)
			flare.BackgroundTransparency = 0.5 - fl * 0.45
			tagTop.TextColor3 = CY:Lerp(WHITE, fl)

			-- orbiting dots
			for i, dot in ipairs(dots) do
				local ang = t * (2.5 + fl * 5) + i * math.pi / 3
				local depth = math.sin(ang)

				dot.Position = UDim2.fromOffset(
					BX + math.cos(ang) * (62 + fl * 40),
					BY + depth * (20 + fl * 8)
				)

				local size = 3 + (depth + 1) * 1.5
				dot.Size = UDim2.fromOffset(size, size)
				dot.BackgroundTransparency = math.clamp(0.5 - 0.45 * depth, 0, 0.95)
			end

			-- streaks flying in from both sides
			for side = 1, 2 do
				local dir = side == 1 and -1 or 1

				for i, bar in ipairs(streaks[side]) do
					local phase = (t * (1.1 + fl * 3) + i / 6 + side * 0.13) % 1

					bar.Position = UDim2.fromOffset(
						BX + dir * (160 - phase * 118),
						BY + (i - 3.5) * 9
					)
					bar.BackgroundTransparency = 1 - math.sin(phase * math.pi) * 0.9
				end
			end

			-- traveling wave on the top and bottom segment bars
			for i = 1, 24 do
				local wave = 0.5 + 0.5 * math.sin(t * 6 - i * 0.5)
				local tr = 1 - math.clamp(wave * 0.85 + fl * 0.3, 0, 1)
				segTop[i].BackgroundTransparency = tr
				segBottom[i].BackgroundTransparency = tr
			end
		end

		-- shared: charge bar + mode description
		box(mp, 10, 142, 340, 1, R_MID)
		ui.chargeTitle = label(mp, "CHARGE", 10, WHITE, 10, 148, 100, 10, LEFT)
		ui.chargeStatus = label(mp, "READY", 10, WHITE, 250, 148, 100, 10, RIGHT)

		ui.segs = {}
		for i = 1, 10 do
			table.insert(ui.segs, box(mp, 10 + (i - 1) * 34, 164, 30, 12, CELL_OFF))
		end

		ui.desc = label(mp, "A <> B PORTAL PAIR", 12, DIMTXT, 10, 186, 340, 14, LEFT)

		-------------------------------------------------------------
		-- SERVER PAGE (shown while the TELEPORT panel is open)
		-- icons + animated rows, same look as the rest of the gun screen
		-------------------------------------------------------------
		ui.serverPage = page()
		ui.serverPage.Visible = false
		local sp = ui.serverPage
		local CYI = ORB_CYAN
		local CARD = Color3.fromRGB(14, 18, 40)

		local function roundOf(f, radius)
			local c = Instance.new("UICorner")
			c.CornerRadius = radius or UDim.new(0.5, 0)
			c.Parent = f
		end

		local function ringBox(parent, x, y, size, thick, color)
			local f = box(parent, x, y, size, size, WHITE, 1)
			roundOf(f)
			local st = Instance.new("UIStroke")
			st.Color = color
			st.Thickness = thick
			st.Parent = f
			return f, st
		end

		local function cornerMarks(parent, x, y, w, h, color, len)
			local out = {}
			local function add(px, py, pw, ph)
				table.insert(out, box(parent, px, py, pw, ph, color))
			end
			add(x, y, len, 2) add(x, y, 2, len)
			add(x + w - len, y, len, 2) add(x + w - 2, y, 2, len)
			add(x, y + h - 2, len, 2) add(x, y + h - len, 2, len)
			add(x + w - len, y + h - 2, len, 2) add(x + w - 2, y + h - len, 2, len)
			return out
		end

		-- 14x14 icons (all drawn from frames, no asset ids needed)
		local function iconPlayers(f, x, y, color)
			local head = box(f, x + 4, y, 6, 6, color)
			roundOf(head)
			local body = box(f, x + 1, y + 7, 12, 7, color)
			roundOf(body, UDim.new(0, 4))
		end

		local function iconPing(f, x, y)
			local bars = {}
			for i = 1, 4 do
				local h = 3 + (i - 1) * 3
				bars[i] = box(f, x + (i - 1) * 4, y + 14 - h, 3, h, CYI)
			end
			return bars
		end

		local function iconPin(f, x, y, color)
			local d = box(f, x + 3, y + 1, 9, 9, color)
			d.Rotation = 45
			local hole = box(f, x + 5.5, y + 3.5, 4, 4, CARD)
			roundOf(hole)
			box(f, x + 3, y + 12, 9, 2, color)
		end

		local function iconClock(f, x, y, color)
			ringBox(f, x, y, 14, 2, color)
			local wrap = box(f, x, y, 14, 14, WHITE, 1)
			box(wrap, 6, 2, 2, 5, color)
			return wrap
		end

		local function iconGlobe(f, x, y, color)
			ringBox(f, x, y, 14, 2, color)
			box(f, x + 6, y + 1, 2, 12, color)
			box(f, x + 1, y + 6, 12, 2, color)
		end

		local function iconLock(f, x, y, color)
			ringBox(f, x + 3, y, 8, 2, color)
			box(f, x + 1, y + 6, 12, 8, color)
			box(f, x + 6, y + 8, 2, 4, CARD)
		end

		-- card
		box(sp, 10, 34, 340, 172, CARD, 0.1)
		ui.sideBar = box(sp, 10, 34, 4, 172, RED)

		-- game icon with animated corner marks + LIVE strip
		box(sp, 20, 42, 94, 94, ORB_NAVY)
		ui.icon = Instance.new("ImageLabel")
		ui.icon.Position = UDim2.fromOffset(21, 43)
		ui.icon.Size = UDim2.fromOffset(92, 92)
		ui.icon.BackgroundColor3 = Color3.fromRGB(10, 12, 26)
		ui.icon.BorderSizePixel = 0
		ui.icon.ScaleType = Enum.ScaleType.Crop
		ui.icon.Image = "rbxthumb://type=GameIcon&id=" .. tostring(game.GameId) .. "&w=150&h=150"
		ui.icon.Parent = sp

		box(sp, 21, 121, 92, 14, Color3.fromRGB(4, 6, 12), 0.25)
		ui.liveDot = box(sp, 27, 125.5, 5, 5, RED)
		roundOf(ui.liveDot)
		label(sp, "LIVE", 10, WHITE, 36, 123, 60, 10, LEFT)
		ui.iconCorners = cornerMarks(sp, 16, 38, 102, 102, RED_HI, 8)

		label(sp, "GAME", 10, ORB_NAVY, 126, 40, 100, 10, LEFT)
		ui.gname = label(sp, "LOADING...", 16, RED_HI, 126, 51, 218, 20, LEFT)
		ui.gname.TextTruncate = Enum.TextTruncate.AtEnd

		-- stat rows: icon + text, slide in when the page opens
		local rows = {}
		local function statRow(y)
			local f = box(sp, 126, y, 224, 16, WHITE, 1)
			local glow = box(f, 0, 0, 220, 16, ORB_NAVY, 0.9)
			table.insert(rows, { frame = f, glow = glow, y = y })
			return f
		end

		local r1 = statRow(76)
		iconPlayers(r1, 2, 1, CYI)
		ui.sline1 = label(r1, "PLAYERS --", 12, WHITE, 24, 1, 190, 14, LEFT)

		local r2 = statRow(94)
		ui.pingBars = iconPing(r2, 2, 1)
		ui.sline2 = label(r2, "PING -- MS", 12, WHITE, 24, 1, 190, 14, LEFT)

		local r3 = statRow(112)
		iconPin(r3, 2, 1, RED_HI)
		ui.sline3 = label(r3, "PLACE --", 12, DIMTXT, 24, 1, 190, 14, LEFT)

		local r4 = statRow(130)
		ui.clockHand = iconClock(r4, 2, 1, CYI)
		ui.sline4 = label(r4, "UP 00:00:00", 12, DIMTXT, 24, 1, 190, 14, LEFT)

		box(sp, 20, 148, 320, 1, R_MID)

		-- server id row (globe = public, lock = private)
		ui.globe = box(sp, 20, 153, 14, 14, WHITE, 1)
		iconGlobe(ui.globe, 0, 0, CYI)
		ui.lock = box(sp, 20, 153, 14, 14, WHITE, 1)
		iconLock(ui.lock, 0, 0, RED_HI)
		ui.lock.Visible = false

		label(sp, "SERVER ID", 10, ORB_NAVY, 40, 156, 100, 10, LEFT)
		ui.skind = label(sp, "PUBLIC", 10, CYI, 240, 156, 100, 10, RIGHT)

		local jobId = game.JobId ~= "" and game.JobId or "STUDIO / LOCAL"
		ui.sid = label(sp, jobId, 12, WHITE, 20, 172, 320, 14, LEFT)
		ui.sid.TextTruncate = Enum.TextTruncate.AtEnd

		-- player fill meter
		ui.fillSegs = {}
		for i = 1, 20 do
			ui.fillSegs[i] = box(sp, 20 + (i - 1) * 16, 192, 14, 6, CELL_OFF)
		end

		ui.pingMs = nil
		ui.fill = 0
		ui.accent2 = CYI

		function ui.animServer(t, since)
			-- rows slide in one after another
			for i, r in ipairs(rows) do
				local d = math.clamp((since - (i - 1) * 0.08) / 0.4, 0, 1)
				local es = 1 - (1 - d) ^ 3
				r.frame.Position = UDim2.fromOffset(126 + (1 - es) * 60, r.y)
				r.glow.BackgroundTransparency = 0.9 - 0.06 * math.sin(t * 3 - i * 0.9)
			end

			-- icon corner marks + LIVE dot
			local pulse = 0.5 + 0.5 * math.sin(t * 4)
			for _, c in ipairs(ui.iconCorners) do
				c.BackgroundTransparency = 0.5 - pulse * 0.5
			end
			ui.liveDot.BackgroundTransparency = math.sin(t * 5) > 0 and 0 or 0.7
			ui.sideBar.BackgroundTransparency = 0.25 * (1 - pulse)

			-- ping bars follow latency
			local ms = ui.pingMs
			local lit = ms == nil and 0 or (ms < 60 and 4 or (ms < 120 and 3 or (ms < 200 and 2 or 1)))
			local pc = ms == nil and DIMTXT or (ms < 120 and ui.accent2 or (ms < 200 and WHITE or RED))
			for i, b in ipairs(ui.pingBars) do
				b.BackgroundColor3 = pc
				b.BackgroundTransparency = i <= lit and 0 or 0.8
			end
			ui.sline2.TextColor3 = pc

			-- clock hand
			ui.clockHand.Rotation = (Workspace.DistributedGameTime * 6) % 360

			-- player fill meter: fills up on open, a bright dot sweeps along it
			local e = math.clamp(since / 0.6, 0, 1)
			local ease = 1 - (1 - e) ^ 3
			local target = math.floor((ui.fill or 0) * #ui.fillSegs + 0.5)
			if (ui.fill or 0) > 0 then target = math.max(target, 1) end
			local shown = math.floor(ease * target + 0.001)
			local sweep = math.floor((t * 14) % #ui.fillSegs) + 1

			for i, seg in ipairs(ui.fillSegs) do
				if i <= shown then
					seg.BackgroundColor3 = i == sweep and WHITE or ui.accent2
				else
					seg.BackgroundColor3 = CELL_OFF
				end
			end
		end

		ui.scan = box(root, 0, 0, 360, 3, WHITE, 0.85)

		ui.flash = box(root, 0, 0, 360, 216, WHITE, 1)
		ui.flash.ZIndex = 20

		-- boot overlay
		ui.boot = box(root, 0, 0, 360, 216, Color3.fromRGB(4, 4, 8))
		ui.boot.ZIndex = 30
		ui.bootText = label(ui.boot, "INITIALIZING", 20, RED_HI, 0, 80, 360, 26, CENTER)
		ui.bootText.ZIndex = 31
		box(ui.boot, 60, 120, 240, 8, Color3.fromRGB(40, 14, 20)).ZIndex = 31
		ui.bootBar = box(ui.boot, 60, 120, 0, 8, RED)
		ui.bootBar.ZIndex = 32

		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 10)
		corner.Parent = root
	end

	-- 3D link: energy beam from the gun panel to the muzzle (BLINK mode)
	local linkBeam
	do
		local a0 = Instance.new("Attachment")
		a0.Name = "PanelLink"
		a0.Position = V(0, 0.3 * S, 0)
		a0.Parent = screen

		local a1 = Instance.new("Attachment")
		a1.Name = "MuzzleLink"
		a1.Position = V(0, 0.45 * S, 0)
		a1.Parent = muzzle

		linkBeam = Instance.new("Beam")
		linkBeam.Name = "PanelMuzzleBeam"
		linkBeam.Attachment0 = a0
		linkBeam.Attachment1 = a1
		linkBeam.FaceCamera = true
		linkBeam.LightEmission = 1
		linkBeam.LightInfluence = 0
		linkBeam.Segments = 16
		linkBeam.Width0 = 0.05 * S
		linkBeam.Width1 = 0.03 * S
		linkBeam.Color = ColorSequence.new(ORB_CYAN)
		linkBeam.Enabled = false
		linkBeam.Parent = screen
	end

	task.spawn(function()
		local ok, info = pcall(function()
			return MarketplaceService:GetProductInfo(game.PlaceId)
		end)

		if ok and type(info) == "table" then
			if ui.gname and ui.gname.Parent then
				ui.gname.Text = string.upper(tostring(info.Name or game.Name))
			end

			task.delay(4, function()
				if ui.icon and ui.icon.Parent and not ui.icon.IsLoaded
					and info.IconImageAssetId and info.IconImageAssetId ~= 0 then
					ui.icon.Image = "rbxassetid://" .. tostring(info.IconImageAssetId)
				end
			end)
		elseif ui.gname and ui.gname.Parent then
			ui.gname.Text = string.upper(game.Name)
		end
	end)

	local accentParts = {}

	do
		for _, d in ipairs(tool:GetChildren()) do
			if d:IsA("BasePart") and d ~= lens and (d.Color == METAL_RED or d.Color == METAL_NAVY) then
				table.insert(accentParts, {
					part = d,
					base = d.Color,
					purple = d.Color == METAL_RED and Color3.fromRGB(120, 45, 185) or Color3.fromRGB(85, 55, 170),
				})
			end
		end
	end

	-----------------------------------------------------------------
	-- gun object + animation
	-----------------------------------------------------------------

	local gun = {
		tool = tool,
		baseGrip = baseGrip,
		toolScale = TOOL_SCALE,
		handle = handle,
		muzzle = muzzle,

		charge = 0,
		chargeTarget = 0,
		flash = 0,

		lastShot = -10,
		bootAt = -10,
		nextInfo = 0,
		serverView = false,
		pageAt = -10,

		shots = 0,
		lastRange = nil,
		switchZ = -0.45,
		fluidColor = ORB_RED,   -- name kept so the bolt colour follows the orb

		hum = nil,
		purpleOn = false,
		purpleAmt = 0,
		redAmt = 0,
	}

	function gun.boot()
		gun.bootAt = os.clock()
	end

	function gun.beginCharge()
		gun.chargeTarget = 1
	end

	function gun.release()
		gun.chargeTarget = 0
		gun.flash = 1
		gun.shots += 1

		muzzleSparks:Emit(22)

		if playAnim then
			playAnim("Fire")
		end
	end

	function gun.update(dt, t)
		gun.charge += (gun.chargeTarget - gun.charge) * math.min(dt * 14, 1)
		gun.flash = math.max(0, gun.flash - dt * 3)

		local bootA = math.clamp((t - gun.bootAt) / 1.1, 0, 1)
		local bootPulse = math.sin(bootA * math.pi)
		local bootBack = TweenService:GetValue(bootA, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

		-- orb colour shows what the NEXT shot will be
		local modeName = MODES[state.mode]
		local target

		local purpleNow = state.outerTab == true

		local redNow = t < (state.tpRedUntil or 0)

		if redNow then
			target = Color3.fromRGB(150, 12, 24)
		elseif purpleNow then
			target = Color3.fromRGB(175, 80, 255)
		elseif modeName == "BLINK" then
			target = ORB_CYAN
		elseif state.nextSlot == 1 then
			target = ORB_RED
		else
			target = ORB_NAVY
		end

		gun.fluidColor = gun.fluidColor:Lerp(target, math.min(dt * 8, 1))

		-- purple skin while OUTERDIMENSIONAL is open
		if purpleNow ~= gun.purpleOn then
			gun.purpleOn = purpleNow
			muzzleSparks.Color = purpleNow
				and ColorSequence.new(Color3.fromRGB(175, 80, 255), Color3.fromRGB(220, 175, 255))
				or ColorSequence.new(ORB_RED, ORB_NAVY)
		end

		gun.purpleAmt += ((purpleNow and 1 or 0) - gun.purpleAmt) * math.min(dt * 8, 1)

		gun.redAmt += ((redNow and 1 or 0) - gun.redAmt) * math.min(dt * 8, 1)

		for _, a in ipairs(accentParts) do
			a.part.Color = a.base:Lerp(a.purple, gun.purpleAmt):Lerp(Color3.fromRGB(110, 8, 18), gun.redAmt)
		end

		local orbColor = gun.fluidColor
		local hot = orbColor:Lerp(WHITE, gun.flash * 0.6)

		-- block orb: grows with charge, pops in on boot
		local grow = (0.2 + 0.8 * bootBack)
			* (1 + gun.charge * 0.2 + gun.flash * 0.3)

		orb.Size = V(1, 1, 1) * 0.24 * grow * S
		orb.Color = hot
		lens.Color = hot
		flashBall.Color = hot

		orbLight.Color = orbColor
		orbLight.Brightness = 1.2 + gun.charge * 4 + gun.flash * 5

		orbHubWeld.C0 = scaleCF(CFrame.new(0, TY + math.sin(t * 2) * 0.03, TZ))

		-- halo rings: spin in different directions, faster while charging
		for _, ring in ipairs(rings) do
			ring.angle += ring.speed * (1 + gun.charge * 2.5 + gun.flash * 2) * dt
			ring.weld.C0 = ring.tilt * CFrame.Angles(0, ring.angle, 0)

			for _, bar in ipairs(ring.bars) do
				bar.Color = hot
			end
		end

		-- whole gun: float, recoil, charge shake
		local shake = gun.charge * 0.012

		local bob = CFrame.new(
			(math.random() - 0.5) * shake * S,
			(math.sin(t * 2.2) * 0.035 + bootPulse * 0.12) * S,
			gun.flash * 0.25 * S
		)

		local rot = CFrame.Angles(
			gun.flash * 0.12 + math.sin(t * 1.3) * 0.015,
			math.sin(t * 0.9) * 0.02,
			math.sin(t * 1.1) * 0.015
		)

		hubWeld.C0 = scaleCF(gunBase) * bob * rot

		-- mode switch marker + trigger
		local switchTarget = modeName == "BLINK" and -0.15 or -0.45
		gun.switchZ += (switchTarget - gun.switchZ) * math.min(dt * 10, 1)
		markerWeld.C0 = scaleCF(CFrame.new(0.42, 0.58, gun.switchZ))

		local pull = math.max(gun.charge, gun.flash)
		triggerWeld.C0 = scaleCF(CFrame.new(0, 0.07, -0.3 + 0.08 * pull))

		-- charge cells
		local frac = math.clamp((t - gun.lastShot) / (CONFIG.FireDelay + 0.35), 0, 1)
		local lit = math.floor(frac * #cells + 0.001)

		for index, cell in ipairs(cells) do
			cell.Color = index <= lit and orbColor or CELL_OFF
		end

		-- muzzle flash (flat, short)
		flashBall.Size = V(1, 1, 1) * (0.2 + gun.flash * 0.8) * S
		flashBall.Transparency = 1 - math.min(gun.flash * 0.95, 0.95)

		-- panel -----------------------------------------------------
		if bootA < 1 then
			ui.boot.Visible = true
			ui.bootBar.Size = UDim2.fromOffset(240 * bootA, 8)
			ui.bootText.Text = "INITIALIZING" .. string.rep(".", math.floor(t * 4) % 4)
		else
			ui.boot.Visible = false
		end

		-- which page: SERVER INFO while the TELEPORT panel is open, otherwise the mode page
		local tw = state.teleportWindow
		local gameMode = state.outerTab == true
		local showServer = gameMode or (tw ~= nil and tw.Visible == true)

		if showServer ~= gun.serverView then
			gun.serverView = showServer
			gun.pageAt = t
			gun.nextInfo = 0
		end

		ui.modePage.Visible = not showServer
		ui.serverPage.Visible = showServer

		local isBlink = modeName == "BLINK"
		local accent = gameMode and Color3.fromRGB(175, 80, 255) or ((not showServer and isBlink) and ORB_CYAN or RED)

		ui.headLine.BackgroundColor3 = accent
		for _, bar in ipairs(ui.bars) do
			bar.BackgroundColor3 = accent:Lerp(WHITE, 0.35)
		end

		ui.title.Text = gameMode and "OUTERDIMENSIONAL" or (showServer and "SERVER INFO" or (modeName .. " MODE"))

		if not showServer then
			ui.linkGroup.Visible = not isBlink
			ui.blinkGroup.Visible = isBlink
			ui.desc.Text = isBlink and "INSTANT JUMP" or "A <> B PORTAL PAIR"

			if isBlink then
				ui.blinkDist.Text = string.format("LAST %d STUDS", math.floor((state.lastBlink or 0) + 0.5))
				ui.blinkCount.Text = "BLINKS " .. tostring(state.blinks or 0)
				ui.animBlink(t)
			else
				for index = 1, 2 do
					local p = portals[index]
					local on = p ~= nil and p.alive == true
					local picked = state.nextSlot == index
					local card = ui.cards[index]

					card.status.Text = on and "ACTIVE" or "OFFLINE"
					card.status.TextColor3 = on and WHITE or DIMTXT
					card.tag.Visible = picked
					card.name.TextColor3 = picked and WHITE or DIMTXT
					card.bg.BackgroundColor3 = picked and Color3.fromRGB(30, 38, 84) or Color3.fromRGB(14, 18, 40)
				end
			end

			-- charge bar (same colour as the charge cells on the gun)
			local segLit = math.floor(frac * #ui.segs + 0.001)
			local segOff = orbColor:Lerp(Color3.fromRGB(6, 8, 16), 0.85)

			for index, seg in ipairs(ui.segs) do
				seg.BackgroundColor3 = index <= segLit and orbColor or segOff
			end

			ui.chargeTitle.TextColor3 = orbColor:Lerp(WHITE, 0.3)
			ui.chargeStatus.TextColor3 = orbColor:Lerp(WHITE, 0.3)
			ui.chargeStatus.Text = frac >= 1 and "READY" or (math.floor(frac * 100) .. "%")
		elseif t > gun.nextInfo then
			-- server info (refreshed twice a second, only while shown)
			gun.nextInfo = t + 0.5

			local ping = "--"
			ui.pingMs = nil
			local okPing, value = pcall(function()
				return player:GetNetworkPing()
			end)

			if okPing and type(value) == "number" then
				local ms = math.floor(value * 1000 + 0.5)
				ping = tostring(ms)
				ui.pingMs = ms
			end

			local count = #Players:GetPlayers()
			local maxPlayers = math.max(Players.MaxPlayers, 1)

			ui.fill = math.clamp(count / maxPlayers, 0, 1)
			ui.sline1.Text = string.format("PLAYERS %d/%d", count, Players.MaxPlayers)
			ui.sline2.Text = "PING " .. ping .. " MS"
			ui.sline3.Text = "PLACE " .. tostring(game.PlaceId)

			local up = math.floor(Workspace.DistributedGameTime)
			local isPrivate = game.PrivateServerId ~= ""

			ui.skind.Text = isPrivate and "PRIVATE" or "PUBLIC"
			ui.skind.TextColor3 = isPrivate and RED_HI or ui.accent2
			ui.globe.Visible = not isPrivate
			ui.lock.Visible = isPrivate

			ui.sline4.Text = string.format(
				"UP %02d:%02d:%02d",
				math.floor(up / 3600), math.floor(up / 60) % 60, up % 60
			)
		end

		if showServer then
			ui.animServer(t, t - (gun.pageAt or t))
		end

		-- quick flash when the page swaps
		local pageFlash = math.clamp(1 - (t - (gun.pageAt or -10)) / 0.35, 0, 1)

		-- 3D beam panel -> muzzle (only in BLINK mode, mode page)
		if linkBeam then
			local beamOn = isBlink and not showServer
			linkBeam.Enabled = beamOn

			if beamOn then
				local fl = math.clamp(1 - (t - ui.blinkFlashAt) / 0.6, 0, 1)
				local p = 0.13 + ((t * (0.9 + fl * 2)) % 1) * 0.74
				local function kp(time, value)
					return NumberSequenceKeypoint.new(time, value)
				end

				linkBeam.Transparency = NumberSequence.new({
					kp(0, 0.85), kp(p - 0.12, 0.85), kp(p, 0.05), kp(p + 0.12, 0.85), kp(1, 0.85),
				})
				linkBeam.Width0 = (0.05 + fl * 0.1) * S
				linkBeam.Width1 = (0.03 + fl * 0.08) * S
				linkBeam.Color = ColorSequence.new(ORB_CYAN:Lerp(WHITE, fl * 0.7))
			end
		end

		ui.scan.Position = UDim2.fromOffset(0, (t * 100) % 216)
		ui.flash.BackgroundTransparency = 1 - math.max(gun.flash * 0.6, pageFlash * 0.5)
	end

	return gun
end


---------------------------------------------------------------------
-- PORTAL VISUALS
---------------------------------------------------------------------

-- These IDs are Decal IDs. An ImageLabel can't always display a Decal ID
-- directly, so we use the thumbnail link (always works), then upgrade to the
-- real image link in the background if the executor supports GetObjects.
local PORTAL_IDS = {
	Center = 107439713876638,
	Outer = 74449528950852,
	Inner = 121210352408484,
}

local PORTAL_IMAGES = {}

local ContentProvider = game:GetService("ContentProvider")

for name, id in pairs(PORTAL_IDS) do
	PORTAL_IMAGES[name] = "rbxthumb://type=Asset&id=" .. id .. "&w=420&h=420"

	task.spawn(function()
		-- GetObjects on a missing asset prints "HTTP 404" errors, so only try it
		-- when the thumbnail link really failed to load
		local probe = Instance.new("ImageLabel")
		probe.Image = PORTAL_IMAGES[name]

		local thumbOk = false

		pcall(function()
			ContentProvider:PreloadAsync({ probe }, function(_, status)
				thumbOk = status == Enum.AssetFetchStatus.Success
			end)
		end)

		probe:Destroy()

		if thumbOk then return end

		local ok, texture = pcall(function()
			local objects = game:GetObjects("rbxassetid://" .. id)
			local object = objects and objects[1]

			if object and (object:IsA("Decal") or object:IsA("Texture")) then
				return object.Texture
			end

			if object and object:IsA("ImageLabel") then
				return object.Image
			end
		end)

		if ok and type(texture) == "string" and texture ~= "" then
			PORTAL_IMAGES[name] = texture
		end
	end)
end

local function makePortalImages(face, accent, tint, boostFn)
	local folder = Instance.new("Folder")
	folder.Name = "PortalImageLayers"
	folder.Parent = face

	local fallbackEdges, fallbackGradients, fallbackArcs, fallbackDiscs = {}, {}, {}, {}

	if CONFIG.FallbackRing then
		for _, side in ipairs({ Enum.NormalId.Front, Enum.NormalId.Back }) do
			local surface = Instance.new("SurfaceGui")
			surface.Name = "FallbackRing"
			surface.Face = side
			surface.AlwaysOnTop = true
			surface.LightInfluence = 0
			surface.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
			surface.PixelsPerStud = 50
			surface.Parent = face

			local ring = Instance.new("Frame")
			ring.Size = UDim2.fromScale(1, 1)
			ring.BackgroundTransparency = 1
			ring.BorderSizePixel = 0
			ring.Parent = surface

			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(0.5, 0)
			corner.Parent = ring

			local edge = Instance.new("UIStroke")
			edge.Thickness = 5
			edge.Transparency = 1 -- hidden until we know the images failed
			edge.Color = WHITE
			edge.Parent = ring

			local gradient = Instance.new("UIGradient")
			gradient.Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, face.Color),
				ColorSequenceKeypoint.new(0.5, accent),
				ColorSequenceKeypoint.new(1, face.Color),
			})
			gradient.Parent = edge

			table.insert(fallbackEdges, edge)
			table.insert(fallbackGradients, gradient)

			-- soft glow disc + two spinning arcs (a full portal made of UI only)
			local disc = Instance.new("Frame")
			disc.AnchorPoint = Vector2.new(0.5, 0.5)
			disc.Position = UDim2.fromScale(0.5, 0.5)
			disc.Size = UDim2.fromScale(0.62, 0.62)
			disc.BackgroundColor3 = accent
			disc.BackgroundTransparency = 1
			disc.BorderSizePixel = 0
			disc.Parent = ring

			local discCorner = Instance.new("UICorner")
			discCorner.CornerRadius = UDim.new(0.5, 0)
			discCorner.Parent = disc

			table.insert(fallbackDiscs, disc)

			for index, scale in ipairs({ 0.82, 0.56 }) do
				local arc = Instance.new("Frame")
				arc.AnchorPoint = Vector2.new(0.5, 0.5)
				arc.Position = UDim2.fromScale(0.5, 0.5)
				arc.Size = UDim2.fromScale(scale, scale)
				arc.BackgroundTransparency = 1
				arc.BorderSizePixel = 0
				arc.Parent = ring

				local arcCorner = Instance.new("UICorner")
				arcCorner.CornerRadius = UDim.new(0.5, 0)
				arcCorner.Parent = arc

				local arcStroke = Instance.new("UIStroke")
				arcStroke.Thickness = 3
				arcStroke.Color = accent:Lerp(WHITE, 0.3)
				arcStroke.Transparency = 1
				arcStroke.Parent = arc

				local arcGrad = Instance.new("UIGradient")
				arcGrad.Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 0),
					NumberSequenceKeypoint.new(0.5, 0),
					NumberSequenceKeypoint.new(0.501, 1),
					NumberSequenceKeypoint.new(1, 1),
				})
				arcGrad.Parent = arcStroke

				table.insert(fallbackArcs, {
					stroke = arcStroke,
					grad = arcGrad,
					speed = index == 1 and 200 or -300,
				})
			end
		end
	end

	local function showFallback()
		for _, edge in ipairs(fallbackEdges) do edge.Transparency = 0 end
		for _, disc in ipairs(fallbackDiscs) do disc.BackgroundTransparency = 0.75 end
		for _, arc in ipairs(fallbackArcs) do arc.stroke.Transparency = 0 end
	end

	local layers = {}

	local settings = {
		{ name = "Outer",  image = PORTAL_IMAGES.Outer,  size = 1.5,    depth = 0.02, speed = 18 },
		{ name = "Inner",  image = PORTAL_IMAGES.Inner,  size = 0.83, depth = 0.04, speed = -30 },
		{ name = "Center", image = PORTAL_IMAGES.Center, size = 0.62, depth = 0.06, speed = 45 },
	}

	for _, data in ipairs(settings) do
		local part = Instance.new("Part")
		part.Name = data.name .. "Layer"
		part.Anchored = true
		part.CanCollide = false
		part.CanTouch = false
		part.CanQuery = false
		part.CastShadow = false
		part.Transparency = 1
		part.Size = Vector3.new(face.Size.X * data.size, face.Size.Y * data.size, 0.02)
		part.Parent = folder

		-- one SurfaceGui per side (Front + Back) so it shows from both directions
		local images = {}

		for _, side in ipairs({ Enum.NormalId.Front, Enum.NormalId.Back }) do
			local surface = Instance.new("SurfaceGui")
			surface.Name = data.name .. "Surface" .. side.Name
			surface.Face = side
			surface.AlwaysOnTop = true
			surface.LightInfluence = 0
			surface.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
			surface.PixelsPerStud = 100
			surface.Parent = part

			local image = Instance.new("ImageLabel")
			image.Name = data.name
			image.BackgroundTransparency = 1
			image.Size = UDim2.fromScale(1, 1)
			image.Image = data.image
			image.ScaleType = Enum.ScaleType.Fit

			if tint then
				image.ImageColor3 = tint
			end
			image.Parent = surface

			table.insert(images, image)
		end

		table.insert(layers, {
			part = part,
			image = images[1],  -- front
			imageBack = images[2],
			size = data.size,
			depth = data.depth,
			speed = data.speed,
		})
	end

	-- if the images haven't loaded after a moment, show the backup ring
	if #fallbackEdges > 0 then
		task.delay(3, function()
			if not face.Parent then return end

			local allLoaded = true

			for _, layer in ipairs(layers) do
				if not layer.image.IsLoaded then
					allLoaded = false
				end
			end

			if not allLoaded then
				showFallback()
			end
		end)
	end

	local connection

	connection = RunService.RenderStepped:Connect(function(dt)
		if not face.Parent then
			connection:Disconnect()
			return
		end

		local nowT = os.clock()

		for _, gradient in ipairs(fallbackGradients) do
			gradient.Rotation = (nowT * 120) % 360
		end

		for _, arc in ipairs(fallbackArcs) do
			arc.grad.Rotation = (nowT * arc.speed) % 360
		end

		for _, layer in ipairs(layers) do
			layer.part.Size = Vector3.new(face.Size.X * layer.size, face.Size.Y * layer.size, 0.02)
			layer.part.CFrame = face.CFrame * CFrame.new(0, 0, -layer.depth)
			layer.image.Rotation = (layer.image.Rotation + layer.speed * (boostFn and boostFn() or 1) * dt) % 360
			layer.imageBack.Rotation = -layer.image.Rotation -- keeps the spin direction the same from behind
		end
	end)

	return folder, connection
end

---------------------------------------------------------------------
-- PORTAL CREATION
---------------------------------------------------------------------

local function surfaceCF(position, normal)
	normal = normal.Unit

	local up = Vector3.yAxis

	if math.abs(normal:Dot(up)) > 0.98 then
		up = Vector3.xAxis
	end

	return CFrame.lookAt(position, position + normal, up)
end

local function mkPart(parent, color, transparency)
	local part = Instance.new("Part")

	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false

	part.Material = Enum.Material.Neon
	part.Color = color
	part.Transparency = transparency or 0

	part.Size = V(0.7, 0.7, 0.7)
	part.Parent = parent

	return part
end

local function createPortal(slot, position, normal, style)
	local height = CONFIG.PortalHeight
	local width = PORTAL_W

	local redFirst = slot == 1

	local color = redFirst and RED or NAVY
	local color2 = redFirst and RED_HI or NAVY_HI

	local cf = surfaceCF(position, normal)

	local folder = Instance.new("Folder")
	folder.Name = "Portal_" .. slot
	folder.Parent = portalFolder

	local portal = {
		slot = slot,
		cf = cf,
		normal = normal,
		H = height,
		W = width,
		rx = width * CONFIG.HitboxScale,
		ry = height * CONFIG.HitboxScale,
		color = color,
		color2 = color2,
		openedAt = os.clock(),
		folder = folder,
		alive = true,
		dead = false,
		seed = math.random() * 10,
	}

	local face = mkPart(folder, color, 1)
	face.Name = "PortalFace"
	face.Size = V(width, height, 0.08)
	face.CFrame = cf
	portal.face = face

	portal.imageFolder, portal.imageConnection = makePortalImages(face, color2, nil, function()
		-- layers spin up fast on open, then settle to normal speed
		local a = math.clamp((os.clock() - portal.openedAt) / 0.9, 0, 1)
		return 1 + 8 * (1 - a) ^ 2
	end)

	local core = mkPart(folder, color, 1)
	core.Name = "PortalCore"
	core.Size = V(width * 0.8, height * 0.8, 0.3)
	core.CFrame = cf
	portal.core = core

	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = 10
	light.Brightness = 0
	light.Parent = core
	portal.light = light

	portal.hum = startHum(core)

	portal.scale = Instance.new("NumberValue")
	portal.scale.Name = "PortalScale"
	portal.scale.Value = 0
	portal.scale.Parent = folder

	portal.openTween = TweenService:Create(
		portal.scale,
		TweenInfo.new(0.5, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ Value = 1 }
	)

	portal.openTween:Play()

	-- open animation rings (same for every portal)
	portal.rings = {}

	for i = 1, 2 do
		local ringPart = mkPart(folder, color2, 1)
		ringPart.Name = "OpenRing" .. i
		ringPart.Size = V(width * 0.4, height * 0.4, 0.02)
		ringPart.CFrame = cf * CFrame.new(0, 0, -0.1)

		local strokes = {}

		for _, side in ipairs({ Enum.NormalId.Front, Enum.NormalId.Back }) do
			local sg = Instance.new("SurfaceGui")
			sg.Face = side
			sg.AlwaysOnTop = true
			sg.LightInfluence = 0
			sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
			sg.PixelsPerStud = 50
			sg.Parent = ringPart

			local f = Instance.new("Frame")
			f.Size = UDim2.fromScale(1, 1)
			f.BackgroundTransparency = 1
			f.Parent = sg

			local c = Instance.new("UICorner")
			c.CornerRadius = UDim.new(0.5, 0)
			c.Parent = f

			local st = Instance.new("UIStroke")
			st.Thickness = 4
			st.Color = color2
			st.Transparency = 1
			st.Parent = f

			table.insert(strokes, st)
		end

		portal.rings[i] = { part = ringPart, strokes = strokes, delay = (i - 1) * 0.15 }
	end

	table.insert(active, portal)

	return portal
end

local function closePortal(portal)
	if not portal or not portal.alive then return end

	portal.alive = false

	if portals[portal.slot] == portal then
		portals[portal.slot] = nil
	end

	if portal.openTween then
		portal.openTween:Cancel()
	end

	cueAt("Close", portal.cf.Position)

	TweenService:Create(
		portal.scale,
		TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
		{ Value = 0 }
	):Play()

	task.delay(0.4, function()
		portal.dead = true
	end)
end

local function openPortal(slot, position, normal)
	if portals[slot] then
		closePortal(portals[slot])
	end

	local portal = createPortal(slot, position, normal)

	portals[slot] = portal

	cueAt("Open", position)

	toast(
		slot == 1 and "A PORTAL OPENED" or "B PORTAL OPENED",
		slot == 1 and RED_HI or NAVY_HI
	)

	return portal
end


local function updatePortal(portal, time)
	if not portal or not portal.scale then return end

	local scale = math.max(portal.scale.Value, 0.02)

	portal.face.Size = V(
		portal.W * scale,
		portal.H * scale,
		0.08
	)

	portal.core.Size = V(
		portal.W * scale * 0.8,
		portal.H * scale * 0.8,
		0.3
	)

	if not portal.alive then
		return
	end

	portal.light.Color = portal.color:Lerp(
		portal.color2,
		0.5 + 0.5 * math.sin(time * 2 + portal.seed)
	)

	-- open flash: the light kicks bright then settles
	local since = os.clock() - (portal.openedAt or 0)
	portal.light.Brightness = 2.2 + math.sin(time * 3) * 0.6 + math.max(0, 1 - since / 0.6) * 6

	-- open animation: two shock rings expand out of the portal
	if portal.rings then
		for _, ring in ipairs(portal.rings) do
			local a = math.clamp((since - ring.delay) / 0.7, 0, 1)

			if a > 0 and a < 1 then
				local k = 0.4 + a * 1.5
				ring.part.Size = V(portal.W * k, portal.H * k, 0.02)

				for _, st in ipairs(ring.strokes) do
					st.Transparency = a
				end
			else
				for _, st in ipairs(ring.strokes) do
					st.Transparency = 1
				end
			end
		end
	end
end


local function destroyPortal(portal)
	if not portal then return end

	if portal.imageConnection then
		portal.imageConnection:Disconnect()
		portal.imageConnection = nil
	end

	if portal.hum then
		portal.hum:Stop()
		portal.hum:Destroy()
		portal.hum = nil
	end

	if portal.folder then
		portal.folder:Destroy()
		portal.folder = nil
	end

	if portal.scale then
		portal.scale:Destroy()
		portal.scale = nil
	end
end

---------------------------------------------------------------------
-- PORTAL TELEPORTATION
---------------------------------------------------------------------

local function inZone(portal, root)
	local relative = portal.cf:PointToObjectSpace(root.Position)

	local x = relative.X / (portal.rx + 0.5)
	local y = relative.Y / (portal.ry + 0.5)

	return x * x + y * y < 1
		and relative.Z < 0.6
		and relative.Z > -3.6
end

local function wantsIn(portal, root, humanoid)
	local normal = portal.normal

	if math.abs(normal.Y) > 0.7 then
		return true
	end

	return humanoid.MoveDirection:Dot(normal) < -0.2
		or root.AssemblyLinearVelocity:Dot(normal) < -4
end

local function flatten(vector)
	return V(vector.X, 0, vector.Z)
end

---------------------------------------------------------------------
-- TELEPORT-BY-PORTAL  (teleport points / players open a temp A+B pair)
---------------------------------------------------------------------

local tempPair
local teleportThrough

local lastFallPortal = 0
local fallPortalBusy = false

-- true while you are in freefall, dropping fast, with no ground close below
local function isFallingHigh(root, humanoid)
	local cfg = CONFIG.FallPortal

	if not cfg or not cfg.Enabled then return false end
	if humanoid:GetState() ~= Enum.HumanoidStateType.Freefall then return false end
	if root.AssemblyLinearVelocity.Y > -cfg.FallSpeed then return false end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { player.Character, portalFolder }

	return Workspace:Raycast(root.Position, V(0, -cfg.MinHeight, 0), params) == nil
end

openPortalTo = function(destCF, color)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not root or not humanoid then return false end

	local look = flatten(root.CFrame.LookVector)
	if look.Magnitude < 0.01 then look = Vector3.zAxis end
	look = look.Unit

	local fallingHigh = isFallingHigh(root, humanoid)

	-- A: 7 studs in front of you facing you, or under your feet if you are falling
	local a

	if fallingHigh then
		a = openPortal(1, root.Position - V(0, 4, 0), Vector3.yAxis)
	else
		a = openPortal(1, root.Position + look * 7, -look)
	end

	-- B: at the destination, you pop out in front of it
	local destLook = flatten(destCF.LookVector)
	if destLook.Magnitude < 0.01 then destLook = Vector3.zAxis end
	destLook = destLook.Unit

	local b = openPortal(2, destCF.Position - destLook * 4, destLook)

	local pair = { a, b }
	tempPair = pair

	-- falling from a great height: drop straight through the portal under you
	if fallingHigh then
		local startedAt = os.clock()

		lastFallPortal = startedAt
		fallPortalBusy = true

		task.delay(CONFIG.FallPortal.Delay, function()
			fallPortalBusy = false

			local char = player.Character
			local currentRoot = char and char:FindFirstChild("HumanoidRootPart")

			if currentRoot and state.lastTeleport < startedAt and a.alive and b.alive then
				teleportThrough(a, b, currentRoot)
			end
		end)
	end

	state.tpRedUntil = os.clock() + 2   -- gun goes dark red for 2 seconds

	task.delay(CONFIG.PortalLifetime, function()
		closePortal(a)
		closePortal(b)
		if tempPair == pair then tempPair = nil end
	end)

	return true
end

teleportThrough = function(source, destination, root)
	local relative = source.cf:ToObjectSpace(root.CFrame)

	local flipped = destination.cf * CFrame.Angles(0, math.pi, 0) * relative

	local localPosition = destination.cf:PointToObjectSpace(flipped.Position)

	-- land OUTSIDE the walk-through zone so you never re-enter the portal
	local gap = destination.rx + 0.5 + CONFIG.ExitGap
	local flat = math.abs(destination.normal.Y) > 0.7

	local outputPosition
	local look
	local outputVelocity

	if flat then
		-- floor / ceiling portal: land BESIDE it, not on it
		local side = flatten(flipped.LookVector)

		if side.Magnitude < 0.2 then
			side = flatten(root.CFrame.LookVector)
		end

		if side.Magnitude < 0.01 then
			side = Vector3.zAxis
		end

		side = side.Unit

		outputPosition = destination.cf.Position + side * gap + destination.normal * 3.5
		look = side
		outputVelocity = side * 10
	else
		-- wall portal: land in front of it, past the zone
		local x = math.clamp(localPosition.X, -destination.rx * 0.8, destination.rx * 0.8)

		outputPosition = destination.cf:PointToWorldSpace(V(x, 0, -math.max(gap, -localPosition.Z)))
		look = flatten(destination.normal)

		if look.Magnitude < 0.01 then
			look = Vector3.zAxis
		end

		local velocity = source.cf:VectorToObjectSpace(root.AssemblyLinearVelocity)

		outputVelocity = destination.cf:VectorToWorldSpace(
			V(-velocity.X, velocity.Y, -velocity.Z)
		)

		local forwardSpeed = outputVelocity:Dot(destination.normal)

		if forwardSpeed < 12 then
			outputVelocity += destination.normal * (12 - forwardSpeed)
		end
	end

	root.CFrame = CFrame.lookAt(outputPosition, outputPosition + look.Unit)
	root.AssemblyLinearVelocity = outputVelocity

	state.armed = false
	state.lastTeleport = os.clock()

	burstAt(source.cf.Position + source.normal * 0.5, source.color, 40)
	burstAt(destination.cf.Position + destination.normal * 0.5, destination.color, 40)

	cueAt("Teleport", source.cf.Position)
	cueAt("Teleport", destination.cf.Position)

	warp(destination.color)

	-- if this was a teleport-point / player portal pair, close it after use
	if tempPair and (source == tempPair[1] or source == tempPair[2]) then
		local pair = tempPair
		tempPair = nil

		task.delay(1.2, function()
			closePortal(pair[1])
			closePortal(pair[2])
		end)
	end
end

-- GAME PORTAL: opens one portal in front of you; walking into it runs
-- the callback (used by OUTERDIMENSIONAL to join a game).
local gate

local function doOpenGatePortal(onEnter, label)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root then return false end

	if gate then
		closePortal(gate.portal)
		gate = nil
	end

	local look = flatten(root.CFrame.LookVector)
	if look.Magnitude < 0.01 then look = Vector3.zAxis end
	look = look.Unit

	local portal = createPortal(2, root.Position + look * 7, -look)

	cueAt("Open", portal.cf.Position)
	toast("PORTAL OPEN // WALK IN TO JOIN " .. string.upper(tostring(label or "")), NAVY_HI)

	gate = { portal = portal, onEnter = onEnter }

	task.delay(CONFIG.PortalLifetime, function()
		if gate and gate.portal == portal then
			gate = nil
		end

		closePortal(portal)
	end)

	return true
end

-- OUTERDIMENSIONAL: the gun fires (purple) and the portal opens where the bolt lands
openGatePortal = function(onEnter, label)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root then return false end

	local look = flatten(root.CFrame.LookVector)
	if look.Magnitude < 0.01 then look = Vector3.zAxis end

	return playTeleportFire(root.Position + look.Unit * 7, function()
		doOpenGatePortal(onEnter, label)
	end)
end

local function checkGate()
	local g = gate
	if not g then return end

	local portal = g.portal

	if not portal.alive then
		gate = nil
		return
	end

	if not portal.scale or portal.scale.Value < 0.8 then return end

	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")

	if not root or not humanoid or humanoid.Health <= 0 then return end

	if not (inZone(portal, root) and wantsIn(portal, root, humanoid)) then return end

	gate = nil

	burstAt(portal.cf.Position + portal.normal * 0.5, portal.color, 40)
	cueAt("Teleport", portal.cf.Position)
	warp(portal.color)

	task.delay(1.2, function()
		closePortal(portal)
	end)

	g.onEnter()
end

local function checkTeleport()
	checkGate()

	local first = portals[1]
	local second = portals[2]

	if not (first and second and first.alive and second.alive) then
		return
	end

	if not (first.scale and second.scale) then
		return
	end

	if first.scale.Value < 0.8 or second.scale.Value < 0.8 then
		return
	end

	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")

	if not root or not humanoid or humanoid.Health <= 0 then
		return
	end

	local inFirst = inZone(first, root)
	local inSecond = inZone(second, root)

	if not (inFirst or inSecond) then
		if os.clock() - state.lastTeleport > 0.25 then
			state.armed = true
		end
		return
	end

	if not state.armed then return end

	if os.clock() - state.lastTeleport < CONFIG.TeleportCooldown then
		return
	end

	if inFirst and wantsIn(first, root, humanoid) then
		teleportThrough(first, second, root)
	elseif inSecond and wantsIn(second, root, humanoid) then
		teleportThrough(second, first, root)
	end
end

---------------------------------------------------------------------
-- FALL PORTAL  (click / tap while falling from a great height)
-- Your SELECTED portal (A or B) opens under your feet and you drop out of
-- the OTHER placed portal. Called from fire() before a normal shot.
-- (Teleporting to a point / player while falling is handled in
-- openPortalTo above.)
---------------------------------------------------------------------

local function tryFallDrop()
	local cfg = CONFIG.FallPortal

	if not cfg or not cfg.Enabled or not equipped or fallPortalBusy then
		return false
	end

	local now = os.clock()

	if now - lastFallPortal < cfg.Cooldown then return false end
	if now - state.lastTeleport < CONFIG.TeleportCooldown then return false end

	-- you come out of the other portal, so it has to be placed and open
	local selected = state.nextSlot
	local destination = portals[selected == 1 and 2 or 1]

	if not (destination and destination.alive and destination.scale and destination.scale.Value >= 0.8) then
		return false
	end

	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")

	if not root or not humanoid or humanoid.Health <= 0 then return false end
	if not isFallingHigh(root, humanoid) then return false end

	lastFallPortal = now
	fallPortalBusy = true

	-- the selected portal opens horizontally just under your feet
	local floorPortal = openPortal(selected, root.Position - V(0, 4, 0), Vector3.yAxis)

	-- close the falling portal after its lifetime
	task.delay(cfg.Lifetime or 3, function()
		closePortal(floorPortal)
	end)

	if currentGun then
		currentGun.lastShot = now
		currentGun.release()
		cue("Fire", currentGun.handle)
	end

	task.delay(cfg.Delay, function()
		fallPortalBusy = false

		local char = player.Character
		local currentRoot = char and char:FindFirstChild("HumanoidRootPart")

		-- skip if something else already teleported you in the meantime
		if currentRoot
			and state.lastTeleport < now
			and floorPortal.alive
			and destination.alive then
			teleportThrough(floorPortal, destination, currentRoot)
		end
	end)

	return true
end

---------------------------------------------------------------------
-- ANIMATIONS
-- R6  : procedural (we offset the arm / torso joints every frame)
-- R15 : plays the animation IDs from CONFIG.Animations.R15
---------------------------------------------------------------------

local anim = {
	character = nil,
	rig = nil,        -- "R6" | "R15"
	joints = nil,     -- R6 motors + their original C0
	tracks = {},      -- R15 loaded tracks
	weight = 0,       -- 0..1 blend while equipped
	target = 0,
	equipAt = -10,
	fireAt = -10,
	twirlAt = -10,
	tpAt = -10,
}

local function animRestore()
	if anim.joints then
		for _, entry in pairs(anim.joints) do
			if entry.motor and entry.motor.Parent then
				entry.motor.C0 = entry.c0
			end
		end
	end

	anim.joints = nil

	for _, track in pairs(anim.tracks) do
		pcall(function()
			track:Stop(0.1)
			track:Destroy()
		end)
	end

	table.clear(anim.tracks)

	anim.character = nil
	anim.rig = nil
end

local function animSetup()
	animRestore()

	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")

	if not humanoid then return end

	anim.character = character

	if humanoid.RigType == Enum.HumanoidRigType.R6 then
		anim.rig = "R6"

		local torso = character:FindFirstChild("Torso")
		local rootPart = character:FindFirstChild("HumanoidRootPart")

		if not torso then return end

		local function entry(motor)
			if motor and motor:IsA("Motor6D") then
				return { motor = motor, c0 = motor.C0 }
			end
		end

		anim.joints = {
			right = entry(torso:FindFirstChild("Right Shoulder")),
			left = entry(torso:FindFirstChild("Left Shoulder")),
			root = entry(rootPart and rootPart:FindFirstChild("RootJoint")),
		}
	else
		anim.rig = "R15"

		local animator = humanoid:FindFirstChildOfClass("Animator")

		if not animator then
			local ok, created = pcall(function()
				local a = Instance.new("Animator")
				a.Parent = humanoid
				return a
			end)

			animator = ok and created or nil
		end

		if not animator then return end

		for name, id in pairs(CONFIG.Animations.R15) do
			if type(id) == "string" and id ~= "" then
				local animation = Instance.new("Animation")
				animation.Name = "PD_" .. name
				animation.AnimationId = id

				local ok, track = pcall(function()
					return animator:LoadAnimation(animation)
				end)

				if ok and track then
					track.Priority = name == "Idle"
						and Enum.AnimationPriority.Action
						or Enum.AnimationPriority.Action2

					if name == "Idle" then
						track.Looped = true
					end

					anim.tracks[name] = track
				end
			end
		end
	end
end

local function animEnsure()
	if anim.character ~= player.Character or not anim.rig then
		animSetup()
	end
end

local function playTrack(name)
	local track = anim.tracks[name]

	if track then
		pcall(function()
			track:Play(0.05)
		end)
	end
end

-- one-shot reactions (R6 procedural + R15 tracks)
playAnim = function(name)
	local now = os.clock()

	if name == "Equip" then
		anim.equipAt = now
	elseif name == "Fire" then
		anim.fireAt = now
	elseif name == "Switch" then
		anim.twirlAt = now
	elseif name == "Teleport" then
		anim.tpAt = now
	end

	playTrack(name)
end

local function animEquipped(on)
	anim.target = on and 1 or 0

	local idle = anim.tracks.Idle

	if on then
		playAnim("Equip")

		if idle and not idle.IsPlaying then
			pcall(function()
				idle:Play(0.2)
			end)
		end
	elseif idle then
		pcall(function()
			idle:Stop(0.2)
		end)
	end
end

local function animUpdate(dt, t)
	anim.weight += (anim.target - anim.weight) * math.min(dt * 9, 1)

	local cfg = CONFIG.Animations.R6
	local k = cfg.Intensity or 1

	-- DRAW: quick-draw from the hip. The gun starts low and tilted back,
	-- whips up fast, overshoots a little and snaps into place.
	local equipA = math.clamp((t - anim.equipAt) / 0.5, 0, 1)
	local equipEase = TweenService:GetValue(equipA, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
	local lowered = 1 - TweenService:GetValue(equipA, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

	-- FIRE: sharp recoil that dies off
	local fireAge = t - anim.fireAt
	local kick = fireAge < 1.2 and math.exp(-fireAge * 10) or 0

	-- MODE SWITCH: simple smooth dip and return (no flip)
	local switchA = math.clamp((t - anim.twirlAt) / 0.4, 0, 1)
	local switchDip = math.sin(switchA * math.pi)

	-- TELEPORT: quick shiver
	local tpAge = t - anim.tpAt
	local shake = tpAge < 0.8 and math.exp(-tpAge * 7) * math.sin(tpAge * 42) or 0

	-- IDLE: slow float
	local swayA = math.sin(t * 1.7) * 0.04 * k
	local swayB = math.cos(t * 1.15) * 0.03 * k

	-- gun itself (smooth equip, mode change dip, recoil). Works on R6 and R15.
	local gun = currentGun

	if gun and gun.tool and gun.baseGrip then
		local target = gun.baseGrip

		if equipped and cfg.GunFX then
			target = gun.baseGrip
				* CFrame.new(
					0.35 * lowered * gun.toolScale,
					(-0.9 * lowered - 0.15 * switchDip) * gun.toolScale,
					(0.45 * kick * k + 0.5 * lowered) * gun.toolScale
				)
				* CFrame.Angles(
					math.rad(14 * kick * k - 70 * lowered + 8 * switchDip),
					math.rad(25 * lowered),
					math.rad(-20 * lowered)
				)
		end

		if gun.tool.Grip ~= target then
			gun.tool.Grip = target
		end
	end

	-- R6 arms
	local joints = anim.joints

	if anim.rig ~= "R6" or not joints then return end

	local w = cfg.Enabled and anim.weight or 0

	local function apply(entry, cf)
		if entry and entry.motor and entry.motor.Parent then
			entry.motor.C0 = cf
		end
	end

	-- not equipped: put every joint back exactly how it was
	if w < 0.003 then
		for _, entry in pairs(joints) do
			apply(entry, entry.c0)
		end
		return
	end

	-- right arm (holds the gun)
	if joints.right then
		local raise = cfg.ArmRaise
			- lowered * 1.4
			+ kick * 0.4 * k
			+ switchDip * 0.15
			+ swayA
			+ shake * 0.1 * k

		local side = swayB + switchDip * 0.05

		apply(
			joints.right,
			joints.right.c0 * CFrame.Angles(0, 0, raise * w) * CFrame.Angles(side * w, 0, 0)
		)
	end

	-- left arm: relaxed guard that flares out for balance on recoil
	if joints.left then
		local raise = -(0.3 * equipEase) - switchDip * 0.1
		local out = -kick * 0.45 * k + swayA

		apply(
			joints.left,
			joints.left.c0 * CFrame.Angles(0, 0, raise * w) * CFrame.Angles(out * w, 0, 0)
		)
	end
end

---------------------------------------------------------------------
-- FIRING / AIMING
---------------------------------------------------------------------

local lastTouchPosition

local function trackTouch(input)
	if input.UserInputType == Enum.UserInputType.Touch then
		lastTouchPosition = Vector2.new(input.Position.X, input.Position.Y)
	end
end

bind(UserInputService.InputBegan, trackTouch)
bind(UserInputService.InputChanged, trackTouch)

local function useCenterAim()
	if CONFIG.AimMode == "Center" then
		return true
	end

	return UserInputService.MouseBehavior == Enum.MouseBehavior.LockCenter
end

local function getAim()
	local camera = Workspace.CurrentCamera
	local ray

	if useCenterAim() then
		local viewport = camera.ViewportSize
		ray = camera:ViewportPointToRay(viewport.X / 2, viewport.Y / 2)
	elseif lastTouchPosition
		and UserInputService:GetLastInputType() == Enum.UserInputType.Touch then
		ray = camera:ScreenPointToRay(lastTouchPosition.X, lastTouchPosition.Y)
	else
		local mouse = UserInputService:GetMouseLocation()
		ray = camera:ViewportPointToRay(mouse.X, mouse.Y)
	end

	return ray.Origin, ray.Direction
end

local function launchBolt(from, to, color, onHit)
	local direction = to - from
	local length = direction.Magnitude

	if length < 0.01 then
		onHit()
		return
	end

	direction = direction.Unit

	local parts = {}

	local function orb(size, orbColor, transparency)
		local part = mkPart(portalFolder, orbColor, transparency)
		part.Shape = Enum.PartType.Ball
		part.Size = V(size, size, size)
		part.Position = from

		table.insert(parts, part)

		return part
	end

	local core = orb(0.65, color:Lerp(WHITE, 0.6), 0)
	local halo = orb(1.4, color, 0.7)

	local orbs = {}

	for index = 1, 3 do
		orbs[index] = orb(0.3, state.outerTab and (index % 2 == 1 and Color3.fromRGB(220, 175, 255) or Color3.fromRGB(150, 110, 255)) or (index % 2 == 1 and RED_HI or NAVY_HI), 0.05)
	end

	local side = direction:Cross(Vector3.yAxis)

	if side.Magnitude < 0.1 then
		side = direction:Cross(Vector3.xAxis)
	end

	side = side.Unit

	local side2 = direction:Cross(side)
	local duration = math.max(length / CONFIG.BoltSpeed, 0.06)

	task.spawn(function()
		local startTime = os.clock()

		while true do
			local elapsed = os.clock() - startTime
			local alpha = elapsed / duration

			if alpha >= 1 then break end

			local position = from:Lerp(to, alpha)

			core.Position = position
			halo.Position = position

			local radius = 0.7 * math.min(1, alpha * 8)

			for index, part in ipairs(orbs) do
				local angle = elapsed * 28 + index * 2.094

				part.Position = position
					+ side * math.cos(angle) * radius
					+ side2 * math.sin(angle) * radius
			end

			RunService.RenderStepped:Wait()
		end

		for _, part in ipairs(parts) do
			part.Transparency = 1
			Debris:AddItem(part, 0.5)
		end

		onHit()
	end)
end

local function blinkTo(position, normal, color)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")

	if not root then return end

	local oldPosition = root.Position
	local destination = position + normal * 3

	local look = flatten(root.CFrame.LookVector)

	if look.Magnitude < 0.01 then
		look = Vector3.zAxis
	end

	burstAt(oldPosition, color, 40)

	root.CFrame = CFrame.lookAt(destination, destination + look.Unit)
	root.AssemblyLinearVelocity = V(0, 0, 0)

	-- feeds the BLINK animation burst in the HUD
	state.blinks += 1
	state.lastBlink = (destination - oldPosition).Magnitude

	burstAt(destination, color, 40)

	cueAt("Teleport", oldPosition)
	cueAt("Teleport", destination)

	warp(color)
end

local tpFireBusy = false

-- charge -> recoil + muzzle flash -> bolt flies to where the portal opens -> impact -> onDone()
playTeleportFire = function(aim, onDone)
	if tpFireBusy then return false end

	local gun = currentGun

	if not equipped or not gun or not gun.tool.Parent then
		onDone()
		return true
	end

	tpFireBusy = true

	gun.beginCharge()
	cue("Charge", gun.handle)

	task.delay(CONFIG.ChargeTime, function()
		if not equipped or currentGun ~= gun or not gun.tool.Parent then
			gun.chargeTarget = 0
			tpFireBusy = false
			onDone()
			return
		end

		gun.release()
		gun.lastShot = os.clock()
		cue("Fire", gun.handle)

		local boltColor = gun.fluidColor or WHITE

		launchBolt(gun.muzzle.Position, aim, boltColor, function()
			burstAt(aim, boltColor, 28)
			cueAt("Impact", aim)
			tpFireBusy = false
			onDone()
		end)
	end)

	return true
end

local lastFire = 0

local function deny(message)
	lastFire = os.clock()
	toast(message, RED_HI)

	if currentGun then
		cue("Deny", currentGun.handle)
	end
end

local function fire()
	if not equipped or not currentGun then return end

	-- OUTERDIMENSIONAL tab: same gun + body fire animation as the main tab,
	-- but the shot is cosmetic (no portal / blink)
	if state.outerTab then
		local nowG = os.clock()
		if nowG - lastFire < CONFIG.FireDelay then return end

		local characterG = player.Character
		local rootG = characterG and characterG:FindFirstChild("HumanoidRootPart")
		local cameraG = Workspace.CurrentCamera
		if not rootG or not cameraG then return end

		lastFire = nowG

		local gunG = currentGun
		local originG, directionG = getAim()

		local paramsG = RaycastParams.new()
		paramsG.FilterType = Enum.RaycastFilterType.Exclude
		paramsG.FilterDescendantsInstances = { characterG, portalFolder }

		local resultG = Workspace:Raycast(originG, directionG * CONFIG.Range, paramsG)
		local targetG = resultG and resultG.Position or (originG + directionG * CONFIG.Range)

		gunG.beginCharge()
		cue("Charge", gunG.handle)

		task.delay(CONFIG.ChargeTime, function()
			if not equipped or currentGun ~= gunG or not gunG.tool.Parent then
				gunG.chargeTarget = 0
				return
			end

			gunG.release()
			gunG.lastShot = os.clock()

			cue("Fire", gunG.handle)

			launchBolt(gunG.muzzle.Position, targetG, gunG.fluidColor or RED, function()
				if resultG then
					burstAt(targetG + resultG.Normal * 0.4, gunG.fluidColor or RED, 22)
				end

				cueAt("Impact", targetG)
			end)
		end)

		return
	end

	local now = os.clock()

	if now - lastFire < CONFIG.FireDelay then return end

	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")

	if not root then return end

	local camera = Workspace.CurrentCamera
	if not camera then return end

	-- falling from a great height: this click opens your selected portal under you
	if MODES[state.mode] == "LINK" and tryFallDrop() then
		lastFire = now
		return
	end

	local origin, direction = getAim()

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character, portalFolder }

	local result = Workspace:Raycast(origin, direction * CONFIG.Range, params)

	if not result then
		deny("NO SURFACE IN RANGE")
		return
	end

	local model = result.Instance:FindFirstAncestorOfClass("Model")

	if model and model:FindFirstChildOfClass("Humanoid") then
		deny("INVALID TARGET")
		return
	end

	lastFire = now

	local gun = currentGun
	local mode = MODES[state.mode]
	local slot = state.nextSlot

	-- no auto alternating: shots always go to the locked slot picked in the HUD

	local hitPosition = result.Position
	local hitNormal = result.Normal
	gun.lastRange = (hitPosition - origin).Magnitude

	gun.beginCharge()
	cue("Charge", gun.handle)

	task.delay(CONFIG.ChargeTime, function()
		if not equipped or currentGun ~= gun or not gun.tool.Parent then
			gun.chargeTarget = 0
			return
		end

		gun.release()
		gun.lastShot = os.clock()

		cue("Fire", gun.handle)

		launchBolt(gun.muzzle.Position, hitPosition, gun.fluidColor or RED, function()
			burstAt(hitPosition + hitNormal * 0.4, RED, 22)
			cueAt("Impact", hitPosition)

			if mode == "BLINK" then
				blinkTo(hitPosition, hitNormal, RED)
			else
				openPortal(slot, hitPosition, hitNormal)
			end
		end)
	end)
end

---------------------------------------------------------------------
-- ACTIONS
---------------------------------------------------------------------

cycleMode = function()
	state.mode = state.mode % #MODES + 1

	refreshUI()

	toast("MODE // " .. MODES[state.mode])

	playAnim("Switch")

	if currentGun then
		cue("Equip", currentGun.handle)
		currentGun.boot()
	end
end

clearPortals = function()
	tempPair = nil

	if gate then
		closePortal(gate.portal)
		gate = nil
	end

	for _, portal in ipairs(active) do
		if portal.alive then
			closePortal(portal)
		end
	end

	toast("PORTALS CLEARED")
end

---------------------------------------------------------------------
-- INPUT
---------------------------------------------------------------------

bind(UserInputService.InputBegan, function(input, gameProcessed)
	if gameProcessed or not equipped or state.outerTab then return end

	if input.KeyCode == Enum.KeyCode.E then
		cycleMode()
	elseif input.KeyCode == Enum.KeyCode.F then
		clearPortals()
	end
end)

---------------------------------------------------------------------
-- EQUIP / UNEQUIP / RESPAWN
---------------------------------------------------------------------

local function onEquip()
	equipped = true
	panel.Visible = true

	applyTint(true)
	refreshUI()

	animEnsure()
	animEquipped(true)

	if currentGun then
		if currentGun.hum then
			currentGun.hum:Stop()
			currentGun.hum:Destroy()
		end

		currentGun.hum = startHum(currentGun.handle)
		currentGun.boot()
		cue("Equip", currentGun.handle)
	end

	toast("PORTAL DEVICE ONLINE", RED_HI)
end

local function onUnequip()
	equipped = false
	panel.Visible = false
	UI.closeWindow()
	crosshair.Visible = false

	applyTint(false)
	animEquipped(false)

	if currentGun then
		if currentGun.hum then
			currentGun.hum:Stop()
			currentGun.hum:Destroy()
			currentGun.hum = nil
		end

		currentGun.chargeTarget = 0
	end
end

local function giveGun()
	local character = player.Character
	if not character then return end

	local backpack = player:FindFirstChildOfClass("Backpack")
		or player:WaitForChild("Backpack", 5)

	if not backpack then
		warn("[Cyber Gauntlet] Backpack not found")
		return
	end

	if currentGun then
		pcall(function()
			currentGun.tool:Destroy()

		end)
	end

	local ok, gunOrError = pcall(buildGun)

	if not ok then
		warn("[Cyber Gauntlet] buildGun failed: " .. tostring(gunOrError))
		return
	end

	local gun = gunOrError
	currentGun = gun

	gun.tool.Equipped:Connect(onEquip)
	gun.tool.Unequipped:Connect(onUnequip)
	gun.tool.Activated:Connect(fire)

	gun.tool.Parent = backpack

end

bind(player.CharacterAdded, function()
	equipped = false
	panel.Visible = false
	crosshair.Visible = false

	applyTint(false)

	-- old character's joints are gone, reset the animation system
	animRestore()
	anim.weight = 0
	anim.target = 0

	task.wait(1)
	animEnsure()
	giveGun()
end)

---------------------------------------------------------------------
-- MAIN LOOP
---------------------------------------------------------------------

bind(RunService.RenderStepped, function(dt)
	local time = os.clock()

	crosshair.Visible = equipped and useCenterAim()

	if currentGun and equipped then
		local ok, err = pcall(currentGun.update, dt, time)

		if not ok and not env.__PortalGunWarned then
			env.__PortalGunWarned = true
			warn("[Portal Device] gun update error: " .. tostring(err))
		end
	end

	animUpdate(dt, time)

	for index = #active, 1, -1 do
		local portal = active[index]

		if portal.dead then
			destroyPortal(portal)
			table.remove(active, index)
		else
			updatePortal(portal, time)
		end
	end

	checkTeleport()
end)

---------------------------------------------------------------------
-- CLEANUP
---------------------------------------------------------------------

env.__PortalGunCleanup = function()
	for _, connection in ipairs(connections) do
		pcall(function()
			connection:Disconnect()
		end)
	end

	pcall(animRestore)

	for _, portal in ipairs(active) do
		pcall(function()
			if portal.openTween then
				portal.openTween:Cancel()
			end

			destroyPortal(portal)
		end)
	end

	table.clear(active)
	table.clear(portals)

	pcall(function() gui:Destroy() end)
	pcall(function() portalFolder:Destroy() end)
	pcall(function() tintFx:Destroy() end)
	pcall(function() bloomFx:Destroy() end)
	pcall(function() blurFx:Destroy() end)

	if currentGun then
		pcall(function()
			currentGun.tool:Destroy()

		end)
	end

	env.__PortalGunCleanup = nil
	equipped = false
	currentGun = nil
end

---------------------------------------------------------------------
-- START
---------------------------------------------------------------------

refreshUI()

if player.Character then
	animEnsure()
	giveGun()
end

print("[Portal Device] loaded. Tap/click = fire | E mode (LINK/BLINK) | F clear portals | G teleport points | H players | tap Portal A/B in the HUD to select a slot | header buttons switch INTERDIMENSIONAL / OUTERDIMENSIONAL (walk into the portal to join a game)")
