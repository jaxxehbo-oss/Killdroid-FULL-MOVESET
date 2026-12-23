-- Killdroid (Single LocalScript)
-- Place in: StarterPlayer > StarterPlayerScripts
-- Works with R6 and R15.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local Debris = game:GetService("Debris")

local player = Players.LocalPlayer

---------------- SOUNDS: paste IDs like "rbxassetid://123456" (empty = silent)
local SOUNDS = {
	Walk = "",
	Jump = "",
	Eject = "rbxassetid://76785335199194",
	RocketExplode = "rbxassetid://134996516840791",
	Teleport = "",
	Fling = "",
	Return = "",
	SummonKillbot = "rbxassetid://129476004484456",
	KillbotFire = "rbxassetid://123404141081849",
	KillbotExpire = "rbxassetid://134996516840791",
	FlightWindup = "rbxassetid://124706276716919",
	MidFlight = "rbxassetid://110616578051665",
	FlightEnd = "rbxassetid://92166256045481",
	Detonate = "rbxassetid://137323819380513",
	Warning = "",
	Explosion = "",
	PropelWindup = "rbxassetid://90924630271152",
	PropelCrash = "rbxassetid://70477020286528",
}

---------------- ANIMATIONS (replicates via Animator to other players)
local ANIMATIONS = {
	Idle = "rbxassetid://138078953460706",
	WalkRun = "rbxassetid://113171690266529",
	Eject = "rbxassetid://92967145033754",
	Detonate = "rbxassetid://98891611261557",
	MidFlight = "rbxassetid://82882451878332",
	FlightStart = "rbxassetid://114630408750358",
}

local COOLDOWN = { Eject = 2.5, Flight = 20, Deploy = 15, Detonate = 25, Propel = 18 }
local BLAST_RADIUS = 10
local PROPEL_RADIUS = 8
local PROPEL_MAX_RANGE = 65
local PROPEL_PREVIEW_TIMEOUT = 5.0
local ROCKET_SPEED = 135
local ROCKET_ROTATION = CFrame.Angles(0, math.rad(90), 0)
local ROCKET_MESH_ID = "124992055962418"
local ROCKET_TEXTURE_ID = ""
local ROCKET_SCALE = Vector3.new(0.2, 0.2, 0.2)
local WELD_TEXTURE = ""
local KILLBOT_FACE_DECAL = "rbxassetid://7156832143"

local KILLBOT_LIFESPAN = 110 -- 110 seconds
local KILLBOT_HEALTHBAR_MAX_DISTANCE = 15
local KILLBOT_STEP_INTERVAL = 0.22 -- chunky step interval (not smooth)
local KILLBOT_SELFDESTRUCT_RANGE = 10

-- Walkfling & sticky teleport tuning
local TELEPORT_LINGER_TIME = 0.38
local DETONATE_STRIKE_LINGER = 0.38
local WALKFLING_SPEED = 6000
local WALKFLING_SPIN = 5000
local TARGET_FLUNG_SPEED = 90

-- Self-fling detection & snap-back tuning (for external flings when NOT actively striking)
local FLING_DETECT_SPEED = 150
local FLING_DETECT_SPIN = 90
local FLING_RECOVER_COOLDOWN = 0.45

local FLIGHT_SPEED = 24
local RISE_SPEED = 24
local HOVER_TIME = 5
local FALL_SPEED = 11

local WALK_SPEED, SPRINT_SPEED = 11, 26
local MAX_KILLBOTS = 4
local KILLBOT_COLORS = { Color3.fromRGB(106, 152, 114), Color3.fromRGB(140, 61, 55) }

local cooldowns: { [string]: number } = {}
local killbotFolder = nil
local botList = {}
local botsMade = 0
local activeStrikes = 0
local isDetonating = false
local isPropelling = false
local propelAiming = false
local propelPreviewOpenedAt = 0
local propelTargetPos = nil
local propelIndicatorPart = nil
local propelIndicatorConn = nil
local slowUntil = 0
local sprinting = false
local flight = nil
local cancelFlightRagdoll = false
local activeFlightSoundLoop = nil
local cinemaGui, normalFov = nil, nil
local lastMoveDustAt = 0

local safePositionCFrame = nil
local lastFlingRecover = 0

-- Loaded AnimationTracks per character
local loadedTracks = {}
local currentLocomotionTrack = nil
local detonateTrack = nil

local WALKFLING_DIRS = {
	Vector3.new(1, 0.5, 0),
	Vector3.new(-1, 0.5, 0),
	Vector3.new(0, 0.5, 1),
	Vector3.new(0, 0.5, -1),
	Vector3.new(1, 0.55, 1),
	Vector3.new(-1, 0.55, -1),
	Vector3.new(1, 0.45, -1),
	Vector3.new(-1, 0.45, 1),
}

local function isEnabled()
	local attr = player:GetAttribute("Killdroid")
	return attr ~= false
end

local function body(): (Model?, Humanoid?, BasePart?)
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if hum and root and hum.Health > 0 and root:IsA("BasePart") then
		return char, hum, root
	end
	return nil, nil, nil
end

local function restoreNormalCamera(hum: Humanoid?)
	local camera = workspace.CurrentCamera
	if camera then
		camera.CameraType = Enum.CameraType.Custom
		if hum and hum.Parent then
			camera.CameraSubject = hum
		end
	end
end

local function getRootPart(model: Model?): BasePart?
	if not model then return nil end
	local part = model:FindFirstChild("HumanoidRootPart")
		or model:FindFirstChild("Torso")
		or model:FindFirstChild("UpperTorso")
	if part and part:IsA("BasePart") then
		return part
	end
	return nil
end

local function getLegHeight(hum: Humanoid?, root: BasePart?): number
	if not hum or not root then return 3 end
	if hum.RigType == Enum.HumanoidRigType.R6 then
		return 3
	end
	return math.max(2, hum.HipHeight + root.Size.Y * 0.5)
end

local function getMoveInput(hum: Humanoid?): Vector3
	local look = workspace.CurrentCamera.CFrame
	local function held(key)
		return UserInputService:IsKeyDown(key) and not UserInputService:GetFocusedTextBox() and 1 or 0
	end
	local x = held(Enum.KeyCode.D) - held(Enum.KeyCode.A)
	local z = held(Enum.KeyCode.W) - held(Enum.KeyCode.S)
	local move = look.RightVector * x + look.LookVector * z
	if x == 0 and z == 0 and hum then
		move = hum.MoveDirection
	end
	move = Vector3.new(move.X, 0, move.Z)
	if move.Magnitude > 0 then
		return move.Unit
	end
	return Vector3.zero
end

---------------- ANIMATOR MANAGEMENT
local function getAnimator(char)
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not hum then return nil end
	local animator = hum:FindFirstChildOfClass("Animator")
	if not animator then
		animator = Instance.new("Animator")
		animator.Parent = hum
	end
	return animator
end

local function loadCharacterAnimations(char)
	table.clear(loadedTracks)
	currentLocomotionTrack = nil
	detonateTrack = nil

	local animator = getAnimator(char)
	if not animator then
		return
	end

	for key, assetId in ANIMATIONS do
		if assetId and assetId ~= "" then
			local anim = Instance.new("Animation")
			anim.AnimationId = assetId
			local ok, track = pcall(function()
				return animator:LoadAnimation(anim)
			end)
			anim:Destroy()
			if ok and track then
				if key == "Idle" or key == "WalkRun" then
					track.Priority = Enum.AnimationPriority.Action
					track.Looped = true
				elseif key == "FlightStart" then
					track.Priority = Enum.AnimationPriority.Action4
					track.Looped = false
				elseif key == "MidFlight" or key == "Detonate" then
					track.Priority = Enum.AnimationPriority.Action4
					track.Looped = true
				elseif key == "Eject" then
					track.Priority = Enum.AnimationPriority.Action4
					track.Looped = false
				end
				loadedTracks[key] = track
			end
		end
	end
end

local function stopTrack(track, fadeTime)
	if track and track.IsPlaying then
		track:Stop(fadeTime or 0.1)
	end
end

local function setLocomotion(desiredKey)
	if not isEnabled() or flight ~= nil or isDetonating or activeStrikes > 0 or isPropelling then
		if currentLocomotionTrack and currentLocomotionTrack.IsPlaying then
			currentLocomotionTrack:Stop(0.1)
		end
		currentLocomotionTrack = nil
		return
	end

	local nextTrack = desiredKey and loadedTracks[desiredKey] or nil
	if nextTrack == currentLocomotionTrack then
		if nextTrack and not nextTrack.IsPlaying then
			nextTrack:Play(0.12)
		end
		return
	end

	if currentLocomotionTrack and currentLocomotionTrack.IsPlaying then
		currentLocomotionTrack:Stop(0.12)
	end
	currentLocomotionTrack = nextTrack
	if nextTrack and not nextTrack.IsPlaying then
		nextTrack:Play(0.12)
	end
end

local function playOneShotAnimation(key, speed)
	local track = loadedTracks[key]
	if not track then return end
	track:Stop(0.05)
	track:Play(0.08)
	track:AdjustSpeed(speed or 1)
	return track
end

local function startDetonateAnimation()
	local track = loadedTracks.Detonate
	if not track then return end
	detonateTrack = track
	track:Stop(0.05)
	track:Play(0.1)
	track:AdjustSpeed(1)
	return track
end

local function stopDetonateAnimation()
	if detonateTrack then
		detonateTrack:AdjustSpeed(1)
		if detonateTrack.IsPlaying then
			detonateTrack:Stop(0.1)
		end
		detonateTrack = nil
	end
end

---------------- LOCAL SOUNDS
local function playSound(name, where, looped)
	local id = SOUNDS[name]
	if not id or id == "" then return nil end

	local sound = Instance.new("Sound")
	sound.SoundId = id
	sound.Looped = looped == true
	sound.Volume = name == "Detonate" and 2 or 1
	sound.RollOffMaxDistance = name == "Detonate" and 10000 or 200
	if name == "Detonate" then
		sound.PlaybackSpeed = 0.5
	end

	if name == "Detonate" then
		sound.Parent = player:WaitForChild("PlayerGui")
		sound.Ended:Connect(function()
			sound:Destroy()
		end)
		Debris:AddItem(sound, 30)
		sound:Play()
		return sound
	end

	if typeof(where) == "Vector3" then
		local spot = Instance.new("Attachment")
		spot.Position = where
		spot.Parent = workspace.Terrain
		Debris:AddItem(spot, 10)
		where = spot
	end
	if not where then
		sound:Destroy()
		return nil
	end

	sound.Parent = where
	if not sound.Looped then
		sound.Ended:Connect(function()
			sound:Destroy()
		end)
	end
	sound:Play()
	return sound
end

local function stopFlightSound()
	if activeFlightSoundLoop then
		activeFlightSoundLoop:Destroy()
		activeFlightSoundLoop = nil
	end
	local _, _, root = body()
	if root then
		playSound("FlightEnd", root)
	end
end

local function movementSounds(char)
	local root = char:WaitForChild("HumanoidRootPart")
	local walk, rising = nil, false
	while char.Parent and player.Character == char do
		local v = root.AssemblyLinearVelocity
		local free = not root.Anchored and flight == nil and activeStrikes == 0 and not isPropelling
		local walking = free and Vector3.new(v.X, 0, v.Z).Magnitude > 2 and math.abs(v.Y) < 3
		if walking and not walk then
			walk = playSound("Walk", root, true)
		elseif not walking and walk then
			walk:Destroy()
			walk = nil
		end
		if free and v.Y > 25 and not rising then
			playSound("Jump", root)
		end
		rising = v.Y > 25
		task.wait(0.1)
	end
	if walk then
		walk:Destroy()
	end
end

---------------- LOCAL VISUALS & WALKFLING TELEPORT STRIKE
local function warningSymbol(root, duration, size)
	local char = root.Parent
	local torso = char and (char:FindFirstChild("UpperTorso") or char:FindFirstChild("Torso")) or root
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromScale(size, size)
	gui.AlwaysOnTop = true

	local function bar(x, y, width, height, rotation)
		local f = Instance.new("Frame")
		f.AnchorPoint = Vector2.new(0.5, 0.5)
		f.Position = UDim2.fromScale(x, y)
		f.Size = UDim2.fromScale(width, height)
		f.Rotation = rotation
		f.BorderSizePixel = 0
		f.BackgroundColor3 = Color3.fromRGB(255, 140, 0)
		f.BackgroundTransparency = 0.45
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(1, 0)
		corner.Parent = f
		f.Parent = gui
	end

	bar(0.5, 0.88, 0.98, 0.09, 0)
	bar(0.275, 0.49, 0.98, 0.09, -60)
	bar(0.725, 0.49, 0.98, 0.09, 60)
	bar(0.5, 0.49, 0.1, 0.3, 0)
	bar(0.5, 0.74, 0.11, 0.11, 0)
	gui.Parent = torso

	task.spawn(function()
		local start = os.clock()
		while os.clock() - start < duration and gui.Parent do
			local pulse = 0.3 + 1.7 * math.abs(math.sin((os.clock() - start) * 14))
			gui.Size = UDim2.fromScale(size * pulse, size * pulse)
			RunService.Heartbeat:Wait()
		end
		gui:Destroy()
	end)
end

local function boom(position, radius)
	local e = Instance.new("Explosion")
	e.Position = position
	e.BlastRadius = radius
	e.BlastPressure = 0
	e.DestroyJointRadiusPercent = 0
	e.Parent = workspace
	if radius > 10 then
		playSound("Explosion", position)
	else
		playSound("RocketExplode", position)
	end
end

local function sampleGroundAt(originPos, ignoreInstances)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignoreInstances
	params.RespectCanCollide = false

	local hit = workspace:Raycast(originPos + Vector3.new(0, 3, 0), Vector3.new(0, -30, 0), params)
	if hit then
		local mat = hit.Material
		local color = hit.Instance and hit.Instance:IsA("BasePart") and hit.Instance.Color or Color3.fromRGB(125, 120, 110)
		if mat == Enum.Material.Grass or mat == Enum.Material.LeafyGrass then
			color = hit.Instance and hit.Instance:IsA("BasePart") and hit.Instance.Color or Color3.fromRGB(75, 135, 65)
		elseif mat == Enum.Material.Sand or mat == Enum.Material.Sandstone then
			color = hit.Instance and hit.Instance:IsA("BasePart") and hit.Instance.Color or Color3.fromRGB(210, 190, 130)
		elseif mat == Enum.Material.Snow or mat == Enum.Material.Glacier or mat == Enum.Material.Ice then
			color = Color3.fromRGB(230, 240, 250)
		elseif mat == Enum.Material.Rock or mat == Enum.Material.Slate or mat == Enum.Material.Basalt then
			color = Color3.fromRGB(110, 108, 105)
		end
		return hit.Position, mat, color
	end
	return originPos, Enum.Material.Rock, Color3.fromRGB(120, 115, 110)
end

local function eruptGround(groundPos, mat, color, radius)
	for i = 1, 14 do
		local angle = (i / 14) * math.pi * 2 + math.random(-15, 15) * 0.01
		local dist = math.random(2, math.max(3, math.floor(radius * 0.9)))
		local outDir = Vector3.new(math.cos(angle), 0, math.sin(angle))

		local chunk = Instance.new("Part")
		chunk.Material = mat
		chunk.Color = color
		chunk.Size = Vector3.new(
			math.random(12, 26) * 0.1,
			math.random(14, 28) * 0.1,
			math.random(12, 26) * 0.1
		)
		chunk.CFrame = CFrame.new(groundPos + outDir * 1.4) * CFrame.Angles(math.random(), math.random(), math.random())
		chunk.Anchored = false
		chunk.CanCollide = true
		chunk.CanQuery = false
		chunk.CanTouch = false
		chunk.AssemblyLinearVelocity = outDir * (dist * 5) + Vector3.new(0, math.random(28, 45), 0)
		chunk.AssemblyAngularVelocity = Vector3.new(math.random(-12, 12), math.random(-12, 12), math.random(-12, 12))
		chunk.Parent = workspace

		Debris:AddItem(chunk, 1.4)
		task.delay(0.8, function()
			if chunk.Parent then
				TweenService:Create(chunk, TweenInfo.new(0.55, Enum.EasingStyle.Quad), { Transparency = 1 }):Play()
			end
		end)
	end
end

local function spawnMovementDust(char, hum, root, isSprint)
	local groundPos, _, groundColor = sampleGroundAt(root.Position, { char, killbotFolder, propelIndicatorPart })
	local puffCount = isSprint and 3 or 2
	for i = 1, puffCount do
		local angle = math.random() * math.pi * 2
		local radial = math.random(4, 15) * 0.1
		local offset = Vector3.new(math.cos(angle) * radial, math.random(2, 8) * 0.1, math.sin(angle) * radial)
		local puff = Instance.new("Part")
		puff.Name = "KilldroidMoveDust"
		puff.Shape = Enum.PartType.Ball
		puff.Material = Enum.Material.SmoothPlastic
		puff.Color = groundColor:Lerp(Color3.fromRGB(235, 232, 225), 0.55)
		puff.Transparency = isSprint and 0.35 or 0.48
		puff.Size = Vector3.one * (isSprint and math.random(9, 15) * 0.1 or math.random(6, 11) * 0.1)
		puff.Position = groundPos + offset
		puff.Anchored = true
		puff.CanCollide = false
		puff.CanQuery = false
		puff.CanTouch = false
		puff.Parent = workspace

		local drift = -hum.MoveDirection * (isSprint and 3.5 or 1.6) + Vector3.new(
			math.random(-15, 15) * 0.1,
			math.random(8, 18) * 0.1,
			math.random(-15, 15) * 0.1
		)
		local life = isSprint and 0.42 or 0.34
		TweenService:Create(puff, TweenInfo.new(life, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Position = puff.Position + drift,
			Size = puff.Size * (isSprint and 2.1 or 1.75),
			Transparency = 1,
		}):Play()
		Debris:AddItem(puff, life + 0.05)
	end
end

local function spawnPropelLandingEffects(groundPos, mat, color)
	eruptGround(groundPos, mat, color, PROPEL_RADIUS + 2)

	for i = 1, 10 do
		local ang = (i / 10) * math.pi * 2 + math.random(-20, 20) * 0.01
		local dir = Vector3.new(math.cos(ang), 0, math.sin(ang))
		local slab = Instance.new("Part")
		slab.Name = "KilldroidPropelDebris"
		slab.Material = mat
		slab.Color = color:Lerp(Color3.fromRGB(60, 58, 55), 0.25)
		slab.Size = Vector3.new(math.random(14, 28) * 0.1, math.random(6, 14) * 0.1, math.random(14, 28) * 0.1)
		slab.CFrame = CFrame.new(groundPos + dir * math.random(10, 45) * 0.1 + Vector3.new(0, 0.3, 0))
			* CFrame.Angles(math.random(-1, 1), math.random(-3, 3), math.random(-1, 1))
		slab.Anchored = false
		slab.CanCollide = true
		slab.CanQuery = false
		slab.CanTouch = false
		slab.AssemblyLinearVelocity = dir * math.random(14, 28) + Vector3.new(0, math.random(22, 38), 0)
		slab.AssemblyAngularVelocity = Vector3.new(math.random(-14, 14), math.random(-14, 14), math.random(-14, 14))
		slab.Parent = workspace
		Debris:AddItem(slab, 1.5)
	end

	local ring = Instance.new("Part")
	ring.Name = "KilldroidPropelShockwave"
	ring.Shape = Enum.PartType.Cylinder
	ring.Material = Enum.Material.Neon
	ring.Color = Color3.fromRGB(255, 115, 30)
	ring.Transparency = 0.2
	ring.Size = Vector3.new(0.45, 2, 2)
	ring.CFrame = CFrame.new(groundPos + Vector3.new(0, 0.25, 0)) * CFrame.Angles(0, 0, math.rad(90))
	ring.Anchored = true
	ring.CanCollide = false
	ring.CanQuery = false
	ring.CanTouch = false
	ring.Parent = workspace

	TweenService:Create(ring, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.new(0.15, PROPEL_RADIUS * 2.8, PROPEL_RADIUS * 2.8),
		Transparency = 1,
	}):Play()
	Debris:AddItem(ring, 0.5)

	local core = Instance.new("Part")
	core.Name = "KilldroidPropelBlastCore"
	core.Shape = Enum.PartType.Ball
	core.Material = Enum.Material.Neon
	core.Color = Color3.fromRGB(255, 195, 70)
	core.Transparency = 0.15
	core.Size = Vector3.one * 1.5
	core.Position = groundPos + Vector3.new(0, 0.8, 0)
	core.Anchored = true
	core.CanCollide = false
	core.CanQuery = false
	core.CanTouch = false
	core.Parent = workspace

	TweenService:Create(core, TweenInfo.new(0.32, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
		Size = Vector3.one * (PROPEL_RADIUS * 1.6),
		Transparency = 1,
	}):Play()
	Debris:AddItem(core, 0.36)

	for i = 1, 10 do
		local ang = (i / 10) * math.pi * 2
		local outDir = Vector3.new(math.cos(ang), 0, math.sin(ang))
		local smoke = Instance.new("Part")
		smoke.Name = "KilldroidPropelSmoke"
		smoke.Shape = Enum.PartType.Ball
		smoke.Material = Enum.Material.SmoothPlastic
		smoke.Color = i % 2 == 0 and Color3.fromRGB(70, 68, 66) or Color3.fromRGB(145, 140, 135)
		smoke.Transparency = 0.3
		smoke.Size = Vector3.one * math.random(18, 30) * 0.1
		smoke.Position = groundPos + outDir * math.random(8, 28) * 0.1 + Vector3.new(0, 0.8, 0)
		smoke.Anchored = true
		smoke.CanCollide = false
		smoke.CanQuery = false
		smoke.CanTouch = false
		smoke.Parent = workspace

		TweenService:Create(smoke, TweenInfo.new(0.95, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Position = smoke.Position + outDir * 6 + Vector3.new(0, math.random(5, 11), 0),
			Size = smoke.Size * 2.4,
			Transparency = 1,
		}):Play()
		Debris:AddItem(smoke, 1.0)
	end

	for i = 1, 12 do
		local ang = math.random() * math.pi * 2
		local spark = Instance.new("Part")
		spark.Name = "KilldroidPropelSpark"
		spark.Material = Enum.Material.Neon
		spark.Color = i % 2 == 0 and Color3.fromRGB(255, 220, 90) or Color3.fromRGB(255, 85, 25)
		spark.Size = Vector3.new(0.22, 0.22, 0.85)
		local targetPos = groundPos + Vector3.new(math.cos(ang) * math.random(4, 12), math.random(4, 13), math.sin(ang) * math.random(4, 12))
		spark.CFrame = CFrame.lookAt(groundPos + Vector3.new(0, 0.5, 0), targetPos)
		spark.Anchored = true
		spark.CanCollide = false
		spark.CanQuery = false
		spark.CanTouch = false
		spark.Parent = workspace

		TweenService:Create(spark, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Position = targetPos,
			Transparency = 1,
		}):Play()
		Debris:AddItem(spark, 0.5)
	end
end

local function spawnMuzzleSparks(originPos, direction, color)
	local col = color or Color3.fromRGB(255, 110, 35)
	for _ = 1, 6 do
		local spread = Vector3.new(math.random(-4, 4) * 0.1, math.random(-4, 4) * 0.1, math.random(-4, 4) * 0.1)
		local dir = (direction + spread).Unit
		local spark = Instance.new("Part")
		spark.Name = "KilldroidMuzzleSpark"
		spark.Material = Enum.Material.Neon
		spark.Color = col
		spark.Size = Vector3.new(0.18, 0.18, 0.7)
		local endPos = originPos + dir * math.random(3, 7)
		spark.CFrame = CFrame.lookAt(originPos, endPos)
		spark.Anchored = true
		spark.CanCollide = false
		spark.CanQuery = false
		spark.CanTouch = false
		spark.Parent = workspace

		TweenService:Create(spark, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Position = endPos,
			Transparency = 1,
		}):Play()
		Debris:AddItem(spark, 0.25)
	end
end

local function createDetonateEffects(root, legOffset)
	local core = Instance.new("Part")
	core.Name = "KilldroidDetonateCore"
	core.Shape = Enum.PartType.Ball
	core.Material = Enum.Material.Neon
	core.Color = Color3.fromRGB(255, 110, 25)
	core.Transparency = 0.55
	core.Size = Vector3.one * 2.2
	core.Anchored = true
	core.CanCollide = false
	core.CanQuery = false
	core.CanTouch = false
	core.CFrame = root.CFrame
	core.Parent = workspace

	local ring = Instance.new("Part")
	ring.Name = "KilldroidDetonateRing"
	ring.Shape = Enum.PartType.Cylinder
	ring.Material = Enum.Material.Neon
	ring.Color = Color3.fromRGB(255, 70, 20)
	ring.Transparency = 0.45
	ring.Size = Vector3.new(0.2, 10, 10)
	ring.Anchored = true
	ring.CanCollide = false
	ring.CanQuery = false
	ring.CanTouch = false
	ring.CFrame = CFrame.new(root.Position.X, root.Position.Y - legOffset + 0.15, root.Position.Z) * CFrame.Angles(0, 0, math.rad(90))
	ring.Parent = workspace

	local lastSparkAt = 0

	local function update(progress, elapsedClock)
		if not core.Parent or not ring.Parent then return end
		local pulse = 0.8 + 0.35 * math.sin(elapsedClock * (10 + progress * 26))
		local coreScale = (2.2 + progress * 7.5) * pulse
		core.Size = Vector3.one * coreScale
		core.Color = Color3.fromRGB(255, 115, 25):Lerp(Color3.fromRGB(255, 240, 150), progress ^ 1.5)
		core.Transparency = math.clamp(0.55 - progress * 0.32, 0.18, 0.65)
		core.CFrame = root.CFrame

		local ringDiameter = 12 + progress * 24
		ring.Size = Vector3.new(0.22, ringDiameter, ringDiameter)
		ring.Color = Color3.fromRGB(255, 75, 20):Lerp(Color3.fromRGB(255, 200, 60), progress)
		ring.Transparency = math.clamp(0.5 - progress * 0.25, 0.2, 0.65)
		ring.CFrame = CFrame.new(root.Position.X, root.Position.Y - legOffset + 0.15, root.Position.Z) * CFrame.Angles(0, 0, math.rad(90))

		local sparkInterval = math.max(0.04, 0.18 - progress * 0.13)
		if (elapsedClock - lastSparkAt) >= sparkInterval then
			lastSparkAt = elapsedClock
			local ang = math.random() * math.pi * 2
			local rad = math.random(25, 75) * 0.1
			local basePos = root.Position + Vector3.new(math.cos(ang) * rad, -legOffset + 0.3, math.sin(ang) * rad)
			local topPos = basePos + Vector3.new(math.cos(ang) * 1.4, math.random(4, 9), math.sin(ang) * 1.4)
			local streak = Instance.new("Part")
			streak.Name = "KilldroidDetonateStreak"
			streak.Material = Enum.Material.Neon
			streak.Color = progress > 0.7 and Color3.fromRGB(255, 235, 130) or Color3.fromRGB(255, 105, 25)
			streak.Size = Vector3.new(0.18, 0.18, 1.3)
			streak.CFrame = CFrame.lookAt(basePos, topPos)
			streak.Anchored = true
			streak.CanCollide = false
			streak.CanQuery = false
			streak.CanTouch = false
			streak.Parent = workspace

			TweenService:Create(streak, TweenInfo.new(0.32, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				Position = topPos,
				Transparency = 1,
			}):Play()
			Debris:AddItem(streak, 0.36)
		end
	end

	local function destroy()
		if core.Parent then core:Destroy() end
		if ring.Parent then ring:Destroy() end
	end

	return update, destroy
end

-- Teleports onto target with velocity lead and applies walkfling momentum on contact while keeping camera still.
local function strike(model, returnCFrame, power, lingerTime)
	local char, hum, root = body()
	local target = getRootPart(model)
	if not char or not hum or not root or not target or not target.Parent then return end

	activeStrikes += 1
	returnCFrame = returnCFrame or safePositionCFrame or root.CFrame

	local camera = workspace.CurrentCamera
	local stillCamCFrame = camera.CFrame
	camera.CameraType = Enum.CameraType.Scriptable
	camera.CFrame = stillCamCFrame

	local mult = power or 1
	local prevAnchored = root.Anchored
	root.Anchored = false

	local prevPlatformStand = hum.PlatformStand
	hum.PlatformStand = true
	hum:ChangeState(Enum.HumanoidStateType.Physics)

	local prevCanCollide = {}
	for _, part in char:GetDescendants() do
		if part:IsA("BasePart") then
			prevCanCollide[part] = part.CanCollide
			part.CanCollide = true
		end
	end

	playSound("Teleport", root)

	local elapsed = 0
	local stepIndex = 0
	local duration = lingerTime or TELEPORT_LINGER_TIME
	local initialTargetPos = target.Position
	local flungSoundPlayed = false

	while elapsed < duration do
		if not char.Parent or player.Character ~= char or not root.Parent or not target.Parent then
			break
		end

		camera.CameraType = Enum.CameraType.Scriptable
		camera.CFrame = stillCamCFrame

		stepIndex += 1
		local rawDir = WALKFLING_DIRS[(stepIndex - 1) % #WALKFLING_DIRS + 1]
		local dir = rawDir.Magnitude > 0 and rawDir.Unit or Vector3.new(0, 1, 0)

		root.CFrame = CFrame.new(target.Position)
		root.AssemblyLinearVelocity = dir * (WALKFLING_SPEED * mult)
		root.AssemblyAngularVelocity = Vector3.new(WALKFLING_SPIN, WALKFLING_SPIN, WALKFLING_SPIN) * mult

		local targetSpeed = target.AssemblyLinearVelocity.Magnitude
		local movedFar = (target.Position - initialTargetPos).Magnitude > 14
		if elapsed > 0.05 and (targetSpeed >= TARGET_FLUNG_SPEED or movedFar) then
			if not flungSoundPlayed then
				flungSoundPlayed = true
				playSound("Fling", target.Position)
			end
			if elapsed >= math.min(0.12, duration * 0.45) then
				break
			end
		end

		local dt = RunService.Heartbeat:Wait()
		elapsed += dt
	end

	for part, canCollide in prevCanCollide do
		if part.Parent then
			part.CanCollide = canCollide
		end
	end
	if hum.Parent then
		hum.PlatformStand = prevPlatformStand
		if hum.Health > 0 then
			hum:ChangeState(Enum.HumanoidStateType.GettingUp)
		end
	end

	if char.Parent and player.Character == char and root.Parent then
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		char:PivotTo(returnCFrame)
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		root.Anchored = prevAnchored
		safePositionCFrame = returnCFrame
		lastFlingRecover = os.clock()
		playSound("Return", root)
	elseif root and root.Parent then
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		root.Anchored = prevAnchored
	end

	if not isDetonating then
		restoreNormalCamera(hum)
	end

	activeStrikes = math.max(0, activeStrikes - 1)
end

---------------- LOCAL ROCKETS & TWIN JETPACK THRUST TRAILS
local function attachRocketTrail(rocket, color)
	local att0 = Instance.new("Attachment")
	att0.Position = Vector3.new(0, 0, 0.85)
	att0.Parent = rocket

	local att1 = Instance.new("Attachment")
	att1.Position = Vector3.new(0, 0, -0.85)
	att1.Parent = rocket

	local trail = Instance.new("Trail")
	trail.Attachment0 = att0
	trail.Attachment1 = att1
	trail.Lifetime = 0.28
	trail.MinLength = 0.05
	trail.LightEmission = 0.85
	trail.FaceCamera = true
	trail.WidthScale = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(1, 0),
	})
	trail.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.15),
		NumberSequenceKeypoint.new(1, 1),
	})
	trail.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, color),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 210, 90)),
	})
	trail.Parent = rocket
end

local function createJetpackThrustBeams(root, color, thrustSpeed, customOffsets)
	local speed = thrustSpeed or 52
	local colorVal = color or Color3.fromRGB(255, 70, 30)
	local downDir = Vector3.new(0, -1, 0)
	local offsets = customOffsets or {
		Vector3.new(-0.95, -1.5, 0.45),
		Vector3.new(0.95, -1.5, 0.45),
	}
	local isMini = customOffsets ~= nil
	local beams = {}

	for _, localOffset in offsets do
		local startPos = root and root.CFrame:PointToWorldSpace(localOffset) or Vector3.zero

		local tip = Instance.new("Part")
		tip.Name = "KilldroidJetpackBeamTip"
		tip.Size = Vector3.new(0.25, 0.25, 0.25)
		tip.Transparency = 1
		tip.Anchored = true
		tip.CanCollide = false
		tip.CanQuery = false
		tip.CanTouch = false
		tip.CFrame = CFrame.lookAt(startPos, startPos + downDir)
		tip.Parent = workspace

		local att0 = Instance.new("Attachment")
		att0.Position = Vector3.new(0, 0, isMini and 0.35 or 0.65)
		att0.Parent = tip

		local att1 = Instance.new("Attachment")
		att1.Position = Vector3.new(0, 0, isMini and -0.35 or -0.65)
		att1.Parent = tip

		local trail = Instance.new("Trail")
		trail.Attachment0 = att0
		trail.Attachment1 = att1
		trail.Lifetime = isMini and 0.24 or 0.34
		trail.MinLength = 0.05
		trail.LightEmission = 0.9
		trail.FaceCamera = true
		trail.WidthScale = NumberSequence.new({
			NumberSequenceKeypoint.new(0, isMini and 0.82 or 1.45),
			NumberSequenceKeypoint.new(1, 0),
		})
		trail.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.12),
			NumberSequenceKeypoint.new(1, 1),
		})
		trail.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, colorVal),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 210, 90)),
		})
		trail.Parent = tip

		local smoke = Instance.new("ParticleEmitter")
		smoke.Color = ColorSequence.new(Color3.fromRGB(210, 210, 215))
		smoke.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, isMini and 0.4 or 0.75),
			NumberSequenceKeypoint.new(1, isMini and 1.05 or 2.2),
		})
		smoke.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.55),
			NumberSequenceKeypoint.new(1, 1),
		})
		smoke.Lifetime = NumberRange.new(0.22, 0.42)
		smoke.Rate = isMini and 12 or 14
		smoke.Speed = NumberRange.new(1.5, 4)
		smoke.SpreadAngle = Vector2.new(20, 20)
		smoke.Parent = tip

		table.insert(beams, {
			localOffset = localOffset,
			tip = tip,
			trail = trail,
			smoke = smoke,
			origin = startPos,
			dist = 0,
		})
	end

	local cycleDist = isMini and 2.0 or 3.8

	local function update(dt)
		for _, b in beams do
			if not root or not root.Parent then
				b.tip.CFrame = CFrame.lookAt(b.origin, b.origin + downDir)
			else
				b.dist += speed * dt
				if b.dist >= cycleDist then
					b.origin = root.CFrame:PointToWorldSpace(b.localOffset)
					b.dist = 0
				end
				local pos = b.origin + downDir * b.dist
				b.tip.CFrame = CFrame.lookAt(pos, pos + downDir)
			end
		end
	end

	local function destroy()
		for _, b in beams do
			b.trail.Enabled = false
			b.smoke.Enabled = false
			Debris:AddItem(b.tip, 0.4)
		end
	end

	return update, destroy
end

local function fireRocket(origin, direction, ignore, returnCFrame, volley, trailColor)
	spawnMuzzleSparks(origin, direction, trailColor)

	local rocket = Instance.new("Part")
	rocket.Size = Vector3.new(0.6, 0.6, 2)
	rocket.Color = trailColor or Color3.fromRGB(255, 80, 40)
	rocket.Material = Enum.Material.Neon

	local turn = CFrame.identity
	if ROCKET_MESH_ID ~= "" then
		local mesh = Instance.new("SpecialMesh")
		mesh.MeshType = Enum.MeshType.FileMesh
		mesh.MeshId = "rbxassetid://" .. ROCKET_MESH_ID
		mesh.TextureId = ROCKET_TEXTURE_ID ~= "" and "rbxassetid://" .. ROCKET_TEXTURE_ID or ""
		mesh.Scale = ROCKET_SCALE
		mesh.Parent = rocket
		rocket.Material = Enum.Material.Plastic
		rocket.Color = trailColor or Color3.fromRGB(255, 0, 0)
		turn = ROCKET_ROTATION
	end

	rocket.Anchored, rocket.CanCollide, rocket.CanQuery, rocket.CanTouch = true, false, false, false
	rocket.CFrame = CFrame.lookAt(origin, origin + direction) * turn
	attachRocketTrail(rocket, trailColor or Color3.fromRGB(255, 70, 30))
	rocket.Parent = workspace

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	params.RespectCanCollide = false

	local life, connection = 0, nil
	connection = RunService.Heartbeat:Connect(function(dt)
		life += dt
		local step = direction * ROCKET_SPEED * dt
		local hit = workspace:Spherecast(rocket.Position, 1, step, params)
		if not hit and life < 4 then
			rocket.CFrame += step
			return
		end
		connection:Disconnect()

		local position = hit and hit.Position or rocket.Position
		for _, child in rocket:GetChildren() do
			if child:IsA("Trail") then
				child.Enabled = false
			end
		end
		Debris:AddItem(rocket, 0.35)
		rocket.Transparency = 1
		boom(position, BLAST_RADIUS)

		local targets = {}
		for _, model in workspace:GetChildren() do
			local hum = model:FindFirstChildOfClass("Humanoid")
			local otherRoot = getRootPart(model)
			if model ~= player.Character and hum and hum.Health > 0 and otherRoot
				and (otherRoot.Position - position).Magnitude <= BLAST_RADIUS
				and not (volley and volley[model]) then
				if volley then
					volley[model] = true
				end
				table.insert(targets, model)
			end
		end

		if #targets > 0 then
			task.spawn(function()
				for _, model in targets do
					strike(model, returnCFrame, 1, TELEPORT_LINGER_TIME)
				end
			end)
		end
	end)
end

---------------- PROPEL LANDING HIGHLIGHT & 5-SECOND PREVIEW
local function clearPropelIndicator()
	propelAiming = false
	propelTargetPos = nil
	propelPreviewOpenedAt = 0
	if propelIndicatorConn then
		propelIndicatorConn:Disconnect()
		propelIndicatorConn = nil
	end
	if propelIndicatorPart and propelIndicatorPart.Parent then
		propelIndicatorPart:Destroy()
	end
	propelIndicatorPart = nil
end

local function computePropelLandingSpot(root)
	local camera = workspace.CurrentCamera
	local screen = UserInputService:GetMouseLocation()
	if UserInputService.PreferredInput == Enum.PreferredInput.Touch then
		screen = camera.ViewportSize / 2
	end

	local ray = camera:ViewportPointToRay(screen.X, screen.Y)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { player.Character, killbotFolder, propelIndicatorPart }
	params.RespectCanCollide = true

	local hit = workspace:Raycast(ray.Origin, ray.Direction * 500, params)
	local rawPoint = hit and hit.Position or (ray.Origin + ray.Direction * 80)

	local flatOffset = Vector3.new(rawPoint.X - root.Position.X, 0, rawPoint.Z - root.Position.Z)
	if flatOffset.Magnitude > PROPEL_MAX_RANGE then
		flatOffset = flatOffset.Unit * PROPEL_MAX_RANGE
	end
	local clampedXZ = Vector3.new(root.Position.X + flatOffset.X, rawPoint.Y + 6, root.Position.Z + flatOffset.Z)

	local groundHit = workspace:Raycast(clampedXZ, Vector3.new(0, -150, 0), params)
	if groundHit then
		return groundHit.Position
	end
	return Vector3.new(clampedXZ.X, root.Position.Y, clampedXZ.Z)
end

local function createPropelIndicator()
	if propelIndicatorPart and propelIndicatorPart.Parent then
		propelIndicatorPart:Destroy()
	end

	local disc = Instance.new("Part")
	disc.Name = "KilldroidPropelLandingArea"
	disc.Shape = Enum.PartType.Cylinder
	disc.Material = Enum.Material.Neon
	disc.Color = Color3.fromRGB(255, 110, 30)
	disc.Transparency = 0.45
	disc.Size = Vector3.new(0.18, PROPEL_RADIUS * 2, PROPEL_RADIUS * 2)
	disc.Anchored = true
	disc.CanCollide = false
	disc.CanQuery = false
	disc.CanTouch = false
	disc.CFrame = CFrame.Angles(0, 0, math.rad(90))
	disc.Parent = workspace

	local ring = Instance.new("SelectionBox")
	ring.Color3 = Color3.fromRGB(255, 190, 50)
	ring.LineThickness = 0.05
	ring.SurfaceTransparency = 0.65
	ring.Adornee = disc
	ring.Parent = disc

	propelIndicatorPart = disc
end

local function beginPropelPreview()
	local char, _, root = body()
	if not char or not root or propelAiming or isPropelling or isDetonating then return end

	clearPropelIndicator()
	propelAiming = true
	propelPreviewOpenedAt = os.clock()
	createPropelIndicator()
	propelTargetPos = computePropelLandingSpot(root)
	if propelIndicatorPart then
		propelIndicatorPart.CFrame = CFrame.new(propelTargetPos + Vector3.new(0, 0.1, 0)) * CFrame.Angles(0, 0, math.rad(90))
	end

	propelIndicatorConn = RunService.RenderStepped:Connect(function()
		local c, _, r = body()
		if not propelAiming or not c or not r or not propelIndicatorPart or not propelIndicatorPart.Parent then
			clearPropelIndicator()
			return
		end
		if (os.clock() - propelPreviewOpenedAt) >= PROPEL_PREVIEW_TIMEOUT then
			clearPropelIndicator()
			return
		end
		local spot = computePropelLandingSpot(r)
		propelTargetPos = spot
		local pulse = 0.35 + 0.2 * math.sin(os.clock() * 14)
		propelIndicatorPart.Transparency = math.clamp(pulse, 0.2, 0.7)
		propelIndicatorPart.CFrame = CFrame.new(spot + Vector3.new(0, 0.1, 0)) * CFrame.Angles(0, 0, math.rad(90))
	end)
end

---------------- CAMERA EFFECTS & FLIGHT
local function endCinema()
	if not cinemaGui then return end
	cinemaGui:Destroy()
	cinemaGui = nil
	if normalFov then
		TweenService:Create(workspace.CurrentCamera, TweenInfo.new(0.2), { FieldOfView = normalFov }):Play()
	end
end

local function startCinema()
	if cinemaGui then return end
	normalFov = workspace.CurrentCamera.FieldOfView
	cinemaGui = Instance.new("ScreenGui")
	cinemaGui.ResetOnSpawn = false
	cinemaGui.IgnoreGuiInset = true
	cinemaGui.DisplayOrder = 10
	cinemaGui.Parent = player:WaitForChild("PlayerGui")

	for _, side in { 0, 1 } do
		local black = Instance.new("Frame")
		black.BackgroundColor3 = Color3.new(0, 0, 0)
		black.BorderSizePixel = 0
		black.AnchorPoint = Vector2.new(0, side)
		black.Position = UDim2.fromScale(0, side)
		black.Size = UDim2.fromScale(1, 0)
		black.Parent = cinemaGui
		TweenService:Create(black, TweenInfo.new(0.8), { Size = UDim2.fromScale(1, 0.13) }):Play()
	end
	TweenService:Create(workspace.CurrentCamera, TweenInfo.new(1.5), { FieldOfView = 42 }):Play()
end

local function shake(duration, strength)
	local start = os.clock()
	RunService:BindToRenderStep("KilldroidShake", Enum.RenderPriority.Camera.Value + 1, function()
		local left = 1 - (os.clock() - start) / duration
		if left <= 0 then
			return RunService:UnbindFromRenderStep("KilldroidShake")
		end
		local function jitter()
			return (math.random() - 0.5) * 2 * strength * left
		end
		local camera = workspace.CurrentCamera
		camera.CFrame *= CFrame.new(jitter() * 0.35, jitter() * 0.35, 0)
			* CFrame.Angles(jitter() * 0.02, jitter() * 0.02, jitter() * 0.03)
	end)
end

local function ragdoll(hum, seconds)
	hum:ChangeState(Enum.HumanoidStateType.Physics)
	task.delay(seconds, function()
		if hum.Health > 0 then
			hum:ChangeState(Enum.HumanoidStateType.GettingUp)
		end
	end)
end

local function nearestPlayer(position): BasePart?
	local best: BasePart? = nil
	local bestDistance = math.huge
	for _, model in workspace:GetChildren() do
		local otherRoot = getRootPart(model)
		local hum = model:FindFirstChildOfClass("Humanoid")
		if model ~= player.Character and otherRoot and hum and hum.Health > 0 then
			local distance = (otherRoot.Position - position).Magnitude
			if distance < bestDistance then
				best, bestDistance = otherRoot, distance
			end
		end
	end
	return best
end

local function makeCrosshair()
	local gui = Instance.new("BillboardGui")
	gui.Name = "KilldroidTarget"
	gui.Size = UDim2.fromScale(7, 7)
	gui.AlwaysOnTop = true
	gui.ResetOnSpawn = false
	gui.Enabled = false
	local red = Color3.fromRGB(255, 30, 30)

	local function frame(parent, x, y, width, height, rotation)
		local f = Instance.new("Frame")
		f.AnchorPoint = Vector2.new(0.5, 0.5)
		f.Position = UDim2.fromScale(x, y)
		f.Size = UDim2.fromScale(width, height)
		f.Rotation = rotation or 0
		f.BorderSizePixel = 0
		f.BackgroundColor3 = red
		f.Parent = parent
		return f
	end

	local spinner = frame(gui, 0.5, 0.5, 1, 1)
	spinner.BackgroundTransparency = 1
	local ring = frame(spinner, 0.5, 0.5, 0.74, 0.74)
	ring.BackgroundTransparency = 1
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = ring
	local outline = Instance.new("UIStroke")
	outline.Color = red
	outline.Thickness = 4
	outline.Parent = ring

	frame(spinner, 0.5, 0.11, 0.05, 0.22)
	frame(spinner, 0.5, 0.89, 0.05, 0.22)
	frame(spinner, 0.11, 0.5, 0.22, 0.05)
	frame(spinner, 0.89, 0.5, 0.22, 0.05)

	frame(gui, 0.5, 0.63, 0.40, 0.04)
	frame(gui, 0.4025, 0.47, 0.37, 0.04, -60)
	frame(gui, 0.5975, 0.47, 0.37, 0.04, 60)
	frame(gui, 0.5, 0.47, 0.045, 0.13)
	frame(gui, 0.5, 0.58, 0.05, 0.045)

	gui.Parent = player:WaitForChild("PlayerGui")
	return gui, spinner
end

local function startFlight()
	local char, hum, root = body()
	if not char or not hum or not root or flight then return end

	cancelFlightRagdoll = false
	local windupOriginCf = root.CFrame
	local rightAxis = windupOriginCf.RightVector
	root.Anchored = true
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	hum.PlatformStand = true
	hum:ChangeState(Enum.HumanoidStateType.Physics)

	local windupRing = Instance.new("Part")
	windupRing.Name = "KilldroidFlightWindupRing"
	windupRing.Shape = Enum.PartType.Cylinder
	windupRing.Material = Enum.Material.Neon
	windupRing.Color = Color3.fromRGB(255, 120, 35)
	windupRing.Transparency = 0.25
	windupRing.Size = Vector3.new(0.2, 8, 8)
	windupRing.CFrame = CFrame.new(root.Position - Vector3.new(0, getLegHeight(hum, root) - 0.1, 0)) * CFrame.Angles(0, 0, math.rad(90))
	windupRing.Anchored = true
	windupRing.CanCollide = false
	windupRing.CanQuery = false
	windupRing.CanTouch = false
	windupRing.Parent = workspace
	TweenService:Create(windupRing, TweenInfo.new(0.95, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.new(0.1, 1.5, 1.5),
		Transparency = 1,
	}):Play()
	Debris:AddItem(windupRing, 1.0)

	local bodyVel = Instance.new("BodyVelocity")
	bodyVel.MaxForce = Vector3.new(1e7, 1e7, 1e7)
	bodyVel.Velocity = Vector3.zero
	bodyVel.Parent = root

	local updateThrust, destroyThrust = createJetpackThrustBeams(root, Color3.fromRGB(255, 70, 30), 54)

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { char, killbotFolder }
	params.RespectCanCollide = true

	local startTrack = loadedTracks.FlightStart
	local midTrack = loadedTracks.MidFlight
	local midStarted = false

	if startTrack then
		startTrack:Stop(0.05)
		startTrack:Play(0.08)
	end

	local t, connection = 0, nil
	local marker, spinner = makeCrosshair()
	local function stop(skipRagdoll)
		if connection then
			connection:Disconnect()
			connection = nil
		end
		destroyThrust()
		stopTrack(startTrack, 0.1)
		stopTrack(midTrack, 0.12)
		if bodyVel and bodyVel.Parent then
			bodyVel:Destroy()
		end
		if marker and marker.Parent then marker:Destroy() end
		if root and root.Parent then
			root.Anchored = false
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
		end
		if hum and hum.Parent then
			hum.PlatformStand = false
			if not skipRagdoll and hum.Health > 0 then
				ragdoll(hum, 1)
			elseif hum.Health > 0 then
				hum:ChangeState(Enum.HumanoidStateType.GettingUp)
			end
		end
		flight = nil
		stopFlightSound()
		cancelFlightRagdoll = false
	end
	flight = function()
		stop(cancelFlightRagdoll)
	end

	connection = RunService.Heartbeat:Connect(function(dt)
		if hum.Health <= 0 or not root.Parent then
			return stop(true)
		end
		if isPropelling then
			return stop(true)
		end

		t += dt

		if t < 1.0 then
			root.Anchored = true
			hum.PlatformStand = true
			local jitterOffset = rightAxis * (math.sin(t * 58) * 0.45)
			root.CFrame = windupOriginCf + jitterOffset
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
			bodyVel.Velocity = Vector3.zero
			return
		end

		if root.Anchored then
			root.CFrame = windupOriginCf
			root.Anchored = false
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
		end

		if activeStrikes > 0 then
			bodyVel.Velocity = Vector3.zero
			return
		end

		local flightElapsed = t - 1.0
		local vertical, move = 0, Vector3.zero

		if flightElapsed >= 0.35 and not midStarted then
			midStarted = true
			stopTrack(startTrack, 0.15)
			if midTrack and not midTrack.IsPlaying then
				midTrack:Play(0.15)
			end
		end

		hum.PlatformStand = true
		move = getMoveInput(hum) * FLIGHT_SPEED

		if flightElapsed < 1.35 then
			vertical = RISE_SPEED * (1 - math.clamp(flightElapsed / 1.35, 0, 0.7))
		elseif flightElapsed < 1.35 + HOVER_TIME then
			vertical = 0
		else
			vertical = -FALL_SPEED
			if flightElapsed > 1.75 then
				local drop = getLegHeight(hum, root) + 1.0
				if workspace:Raycast(root.Position, Vector3.new(0, -drop, 0), params) then
					stop(false)
					return
				end
			end
		end
		bodyVel.Velocity = move + Vector3.new(0, vertical, 0)
		updateThrust(dt)

		local target = nearestPlayer(root.Position)
		marker.Adornee = target
		marker.Enabled = target ~= nil
		spinner.Rotation = (flightElapsed * 180) % 360
		if target and (target.Position - root.Position).Magnitude > 0.5 then
			local desiredCf = CFrame.lookAt(root.Position, target.Position)
			root.CFrame = root.CFrame:Lerp(desiredCf, math.clamp(dt * 12, 0, 1))
			root.AssemblyAngularVelocity = Vector3.zero
		end
	end)
end

---------------- KILLBOT ASSEMBLY, ANTENNA, JETPACK & CLICK SELF-DESTRUCT
local function selfDestructKillbot(botEntry)
	if not botEntry or botEntry.destroying then return end
	botEntry.destroying = true

	if botEntry.thrustConn then
		botEntry.thrustConn:Disconnect()
		botEntry.thrustConn = nil
	end
	if botEntry.destroyThrust then
		botEntry.destroyThrust()
		botEntry.destroyThrust = nil
	end

	local idx = table.find(botList, botEntry)
	if idx then
		table.remove(botList, idx)
		player:SetAttribute("Killbots", #botList)
	end

	local pos = botEntry.ball.Parent and botEntry.ball.Position or botEntry.model:GetPivot().Position
	boom(pos, 8)
	spawnMuzzleSparks(pos, Vector3.new(0, 1, 0), botEntry.accentColor)
	playSound("KillbotExpire", pos)

	if botEntry.model and botEntry.model.Parent then
		botEntry.model:Destroy()
	end
end

local function attachKillbotHealthBar(botEntry, lifespan)
	local gui = Instance.new("BillboardGui")
	gui.Name = "ClassicKillbotHealth"
	gui.Size = UDim2.fromOffset(88, 12)
	gui.StudsOffset = Vector3.new(0, 3.2, 0)
	gui.AlwaysOnTop = false
	gui.MaxDistance = KILLBOT_HEALTHBAR_MAX_DISTANCE
	gui.Parent = botEntry.ball

	local outer = Instance.new("Frame")
	outer.Size = UDim2.fromScale(1, 1)
	outer.BackgroundColor3 = Color3.new(0, 0, 0)
	outer.BorderSizePixel = 0
	outer.Parent = gui

	local innerBg = Instance.new("Frame")
	innerBg.Position = UDim2.fromOffset(2, 2)
	innerBg.Size = UDim2.new(1, -4, 1, -4)
	innerBg.BackgroundColor3 = Color3.fromRGB(20, 20, 20)
	innerBg.BorderSizePixel = 0
	innerBg.Parent = outer

	local fill = Instance.new("Frame")
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = Color3.fromRGB(50, 220, 50)
	fill.BorderSizePixel = 0
	fill.Parent = innerBg

	local bornAt = os.clock()
	task.spawn(function()
		while botEntry.model.Parent and not botEntry.destroying do
			local elapsed = os.clock() - bornAt
			local ratio = math.clamp(1 - (elapsed / lifespan), 0, 1)
			fill.Size = UDim2.fromScale(ratio, 1)

			if ratio > 0.5 then
				local t = (1 - ratio) * 2
				fill.BackgroundColor3 = Color3.fromRGB(50, 220, 50):Lerp(Color3.fromRGB(240, 210, 30), t)
			else
				local t = (0.5 - ratio) * 2
				fill.BackgroundColor3 = Color3.fromRGB(240, 210, 30):Lerp(Color3.fromRGB(220, 40, 40), t)
			end

			if ratio <= 0 then
				selfDestructKillbot(botEntry)
				return
			end

			task.wait(0.1)
		end
	end)
end

local function buildKillbotModel(anchorPos, lookDir, accentColor)
	local model = Instance.new("Model")
	model.Name = "Killbot"

	local botScale = 0.86
	local ballColor = accentColor:Lerp(Color3.fromRGB(165, 195, 168), 0.25)
	local antennaColor = Color3.fromRGB(20, 36, 44)
	local antennaTipColor = ballColor:Lerp(Color3.fromRGB(235, 245, 235), 0.35)
	local jetpackColor = Color3.fromRGB(55, 58, 65)

	-- Main spherical Killbot body
	local ball = Instance.new("Part")
	ball.Name = "KillbotBall"
	ball.Shape = Enum.PartType.Ball
	ball.Material = Enum.Material.SmoothPlastic
	ball.Color = ballColor
	ball.Size = Vector3.new(3.8, 3.8, 3.8) * botScale
	ball.Anchored = true
	ball.CanCollide = false
	ball.CanQuery = true
	ball.CanTouch = false
	ball.CFrame = CFrame.lookAt(anchorPos, anchorPos + lookDir)
	ball.Parent = model
	model.PrimaryPart = ball

	-- Invisible face part on the front (-Z) so the smile decal covers most of the face cleanly
	local facePart = Instance.new("Part")
	facePart.Name = "KillbotFacePlate"
	facePart.Size = Vector3.new(3.1, 3.1, 0.15) * botScale
	facePart.Transparency = 1
	facePart.Anchored = true
	facePart.CanCollide = false
	facePart.CanQuery = false
	facePart.CanTouch = false
	facePart.Parent = model

	local smileDecal = Instance.new("Decal")
	smileDecal.Name = "KillbotSmile"
	smileDecal.Texture = KILLBOT_FACE_DECAL
	smileDecal.Face = Enum.NormalId.Front
	smileDecal.Parent = facePart

	local function makePart(name, size, shape, mat, col, localOffset, transparency, addWeldTexture)
		local p = Instance.new("Part")
		p.Name = name
		p.Shape = shape or Enum.PartType.Block
		p.Material = mat
		p.Color = col
		p.Size = size * botScale
		p.Transparency = transparency or 0
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = true
		p.CanTouch = false
		p.CFrame = ball.CFrame * localOffset
		p.Parent = model

		if addWeldTexture ~= false then
			for _, face in Enum.NormalId:GetEnumItems() do
				local texture = Instance.new("Texture")
				texture.Face = face
				texture.Texture = WELD_TEXTURE
				texture.StudsPerTileU, texture.StudsPerTileV = 1, 1
				texture.Parent = p
			end
		end

		return {
			part = p,
			localOffset = localOffset,
		}
	end

	-- Top antenna (matching reference position, without bottom orange bumps) + bigger rear jetpack
	local attachedParts = {
		{
			part = facePart,
			localOffset = CFrame.new(0, 0, -1.92 * botScale),
		},
		makePart(
			"KillbotAntenna",
			Vector3.new(0.45, 1.55, 0.45),
			Enum.PartType.Block,
			Enum.Material.SmoothPlastic,
			antennaColor,
			CFrame.new(0.55 * botScale, 2.15 * botScale, 0.52 * botScale)
		),
		makePart(
			"KillbotAntennaTip",
			Vector3.new(0.5, 0.42, 0.5),
			Enum.PartType.Block,
			Enum.Material.SmoothPlastic,
			antennaTipColor,
			CFrame.new(0.55 * botScale, 3.12 * botScale, 0.52 * botScale)
		),
		-- Square jetpack on the back (+Z)
		makePart(
			"KillbotTinyJetpack",
			Vector3.new(1.45, 1.45, 0.95),
			Enum.PartType.Block,
			Enum.Material.Metal,
			jetpackColor,
			CFrame.new(0, -0.05 * botScale, 2.02 * botScale)
		),
	}

	local entry = {
		model = model,
		ball = ball,
		facePart = facePart,
		attachedParts = attachedParts,
		accentColor = accentColor,
		destroying = false,
	}

	local function applyPose(baseCf)
		ball.CFrame = baseCf
		for _, item in attachedParts do
			if item.part.Parent then
				item.part.CFrame = baseCf * item.localOffset
			end
		end
	end

	entry.applyPose = applyPose
	applyPose(ball.CFrame)

	-- Constant flight thrust trail/smoke effect on the jetpack while alive
	local updateThrust, destroyThrust = createJetpackThrustBeams(
		ball,
		Color3.fromRGB(255, 70, 30),
		44,
		{
			Vector3.new(-0.36 * botScale, -0.78 * botScale, 2.02 * botScale),
			Vector3.new(0.36 * botScale, -0.78 * botScale, 2.02 * botScale),
		}
	)
	entry.destroyThrust = destroyThrust
	entry.thrustConn = RunService.Heartbeat:Connect(function(dt)
		if entry.destroying or not ball.Parent then
			return
		end
		updateThrust(dt)
	end)

	model.Parent = killbotFolder

	return entry
end

---------------- ABILITIES
local function aimPoint()
	local camera = workspace.CurrentCamera
	local screen = UserInputService:GetMouseLocation()
	if UserInputService.PreferredInput == Enum.PreferredInput.Touch then
		screen = camera.ViewportSize / 2
	end
	local ray = camera:ViewportPointToRay(screen.X, screen.Y)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { player.Character, killbotFolder }
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 500, params)
	return hit and hit.Position or ray.Origin + ray.Direction * 500
end

local abilities = {}
local readyAt = {}

function abilities.Eject(aim)
	local char, hum, root = body()
	if not char or not hum or not root or typeof(aim) ~= "Vector3" or aim ~= aim then return end
	playOneShotAnimation("Eject", 1)
	playSound("Eject", root)
	if not flight then
		slowUntil = os.clock() + 0.5
		task.wait(0.5)
		if player.Character ~= char or hum.Health <= 0 then return end
	end
	local origin = root.Position + root.CFrame.LookVector * 3
	if (aim - origin).Magnitude < 0.1 then return end
	local direction = (aim - origin).Unit
	local side = root.CFrame.RightVector * 0.8
	local volley = {}
	for _, offset in { -side, side } do
		fireRocket(origin + offset, direction, { char, killbotFolder }, root.CFrame, volley, Color3.fromRGB(255, 65, 35))
	end
end

function abilities.Flight()
	local char, _, root = body()
	if not char or not root or flight then return end
	warningSymbol(root, 1, 3)
	playSound("FlightWindup", root)
	task.delay(1, function()
		if flight and root.Parent and not activeFlightSoundLoop then
			activeFlightSoundLoop = playSound("MidFlight", root, true)
		end
	end)
	startFlight()
end

function abilities.Deploy()
	local char, _, root = body()
	if not char or not root then return end
	if not killbotFolder then
		killbotFolder = Instance.new("Folder")
		killbotFolder.Name = "KilldroidLocalBots_" .. player.Name
		killbotFolder.Parent = workspace
	end

	if #botList >= MAX_KILLBOTS then
		local oldest = botList[1]
		selfDestructKillbot(oldest)
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { char, killbotFolder }
	local start = root.Position + root.CFrame.LookVector * 4.5
	local ground = workspace:Raycast(start, Vector3.new(0, -100, 0), params)

	botsMade += 1
	local botColor = KILLBOT_COLORS[(botsMade - 1) % #KILLBOT_COLORS + 1]
	local anchorPos = ground and ground.Position + Vector3.new(0, 5.4, 0) or start
	local botEntry = buildKillbotModel(anchorPos, root.CFrame.LookVector, botColor)

	table.insert(botList, botEntry)
	player:SetAttribute("Killbots", #botList)
	attachKillbotHealthBar(botEntry, KILLBOT_LIFESPAN)

	spawnMuzzleSparks(anchorPos, Vector3.new(0, 1, 0), botColor)
	playSound("SummonKillbot", botEntry.ball)

	local currentBaseCf = botEntry.ball.CFrame

	-- Stationary chunky step loop: stays where deployed, aims face toward nearby targets in steps
	task.spawn(function()
		while botEntry.model.Parent and not botEntry.destroying do
			local bobOffset = math.sin(os.clock() * 7) * 0.35
			local stepPos = anchorPos + Vector3.new(0, bobOffset, 0)
			local bestTarget = nil
			local bestDist = 30
			for _, model in workspace:GetChildren() do
				local hum = model:FindFirstChildOfClass("Humanoid")
				local otherRoot = getRootPart(model)
				if model ~= player.Character and hum and hum.Health > 0 and otherRoot then
					local d = (otherRoot.Position - stepPos).Magnitude
					if d <= bestDist then
						bestTarget = otherRoot
						bestDist = d
					end
				end
			end

			if bestTarget and (bestTarget.Position - stepPos).Magnitude > 0.05 then
				currentBaseCf = CFrame.lookAt(stepPos, bestTarget.Position)
			else
				currentBaseCf = CFrame.new(stepPos) * currentBaseCf.Rotation
			end

			botEntry.applyPose(currentBaseCf)
			task.wait(KILLBOT_STEP_INTERVAL)
		end
	end)

	-- Missile loop: points face directly at the target and fires a rocket
	task.spawn(function()
		while botEntry.model.Parent and not botEntry.destroying do
			local stepPos = currentBaseCf.Position
			local best, bestDistance = nil, 30
			for _, model in workspace:GetChildren() do
				local hum = model:FindFirstChildOfClass("Humanoid")
				local otherRoot = getRootPart(model)
				if model ~= player.Character and hum and hum.Health > 0 and otherRoot then
					local distance = (otherRoot.Position - stepPos).Magnitude
					if distance <= bestDistance then
						best, bestDistance = otherRoot, distance
					end
				end
			end

			if best then
				local aimCf = CFrame.lookAt(stepPos, best.Position)
				currentBaseCf = aimCf
				botEntry.applyPose(currentBaseCf)

				local direction = (best.Position - stepPos).Unit
				playSound("KillbotFire", botEntry.ball)
				local currentChar, _, currentRoot = body()
				local returnSpot = currentRoot and currentRoot.CFrame
				if currentChar then
					fireRocket(stepPos + direction * 2.2, direction, { botEntry.model, killbotFolder, currentChar }, returnSpot, nil, botEntry.accentColor)
				end
				task.wait(2.8)
			else
				task.wait(0.1)
			end
		end
	end)
end

local function findClickedKillbotWithinRange(root: BasePart): any?
	local camera = workspace.CurrentCamera
	if not camera then return nil end

	local screen = UserInputService:GetMouseLocation()
	if UserInputService.PreferredInput == Enum.PreferredInput.Touch then
		screen = camera.ViewportSize / 2
	end

	local ray = camera:ViewportPointToRay(screen.X, screen.Y)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = killbotFolder and { killbotFolder } or {}
	params.RespectCanCollide = false

	local hit = workspace:Raycast(ray.Origin, ray.Direction * 500, params)
	if not hit or not hit.Instance then return nil end

	for _, entry in botList do
		if not entry.destroying and hit.Instance:IsDescendantOf(entry.model) then
			local botPos = entry.ball.Parent and entry.ball.Position or entry.model:GetPivot().Position
			if (botPos - root.Position).Magnitude <= KILLBOT_SELFDESTRUCT_RANGE then
				return entry
			end
		end
	end

	return nil
end

function abilities.Detonate()
	local char, hum, root = body()
	if not char or not hum or not root or isDetonating then return end
	isDetonating = true

	local detonateSound = playSound("Detonate", root)
	local prevPlatformStand = hum.PlatformStand
	local prevAutoRotate = hum.AutoRotate
	local legOffset = getLegHeight(hum, root)

	local floorParams = RaycastParams.new()
	floorParams.FilterType = Enum.RaycastFilterType.Exclude
	floorParams.FilterDescendantsInstances = { char, killbotFolder }
	floorParams.RespectCanCollide = true

	local function getGroundedY(posY)
		local hit = workspace:Raycast(Vector3.new(root.Position.X, posY + 2, root.Position.Z), Vector3.new(0, -(legOffset + 12), 0), floorParams)
		if hit then
			return hit.Position.Y + legOffset
		end
		return posY
	end

	local updateDetonateFx, destroyDetonateFx = createDetonateEffects(root, legOffset)

	local function cleanupDetonate()
		destroyDetonateFx()
		stopDetonateAnimation()
		if hum and hum.Parent then
			hum.PlatformStand = prevPlatformStand
			hum.AutoRotate = prevAutoRotate
		end
	end

	hum.AutoRotate = false
	startCinema()

	local lockDuration = 2.5
	local countdownDuration = 8.0
	local totalDuration = lockDuration + countdownDuration -- 10.5s total before explosion
	local lockStartCf = CFrame.new(root.Position.X, getGroundedY(root.Position.Y), root.Position.Z) * root.CFrame.Rotation
	local lockRightAxis = lockStartCf.RightVector

	root.Anchored = true
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	hum.PlatformStand = true
	root.CFrame = lockStartCf
	warningSymbol(root, lockDuration, 4.5)

	local lockStart = os.clock()
	while os.clock() - lockStart < lockDuration do
		if player.Character ~= char or hum.Health <= 0 or not root.Parent then
			if detonateSound and detonateSound.Parent then detonateSound:Destroy() end
			cleanupDetonate()
			endCinema()
			isDetonating = false
			return
		end

		local lockElapsed = os.clock() - lockStart
		local sideOffset = lockRightAxis * (math.sin(lockElapsed * 70) * 0.55)
		root.Anchored = true
		hum.PlatformStand = true
		root.CFrame = lockStartCf + sideOffset
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		updateDetonateFx(math.clamp(lockElapsed / totalDuration, 0, 1), os.clock())
		RunService.Heartbeat:Wait()
	end

	if player.Character ~= char or hum.Health <= 0 or not root.Parent then
		if detonateSound and detonateSound.Parent then detonateSound:Destroy() end
		cleanupDetonate()
		endCinema()
		isDetonating = false
		return
	end

	root.CFrame = lockStartCf
	root.Anchored = false
	hum.PlatformStand = true

	warningSymbol(root, countdownDuration, 6)
	local warning = playSound("Warning", root)

	local track = startDetonateAnimation()
	local countdownStart = os.clock()
	local yawAngle = 0
	while os.clock() - countdownStart < countdownDuration do
		if player.Character ~= char or hum.Health <= 0 or not root.Parent then
			if warning then warning:Destroy() end
			if detonateSound and detonateSound.Parent then detonateSound:Destroy() end
			cleanupDetonate()
			endCinema()
			isDetonating = false
			return
		end

		local dt = RunService.Heartbeat:Wait()
		local elapsed = lockDuration + (os.clock() - countdownStart)
		local progress = math.clamp(elapsed / totalDuration, 0, 1)
		local remaining = totalDuration - elapsed

		if track and track.IsPlaying then
			track:AdjustSpeed(1 + (progress ^ 2) * 8)
		end

		hum.PlatformStand = true
		local walkDir = getMoveInput(hum)
		local speedMul = sprinting and SPRINT_SPEED or WALK_SPEED
		local spinRate = remaining <= 1.5
			and (65 + (1 - math.clamp(remaining / 1.5, 0, 1)) * 95)
			or (8 + (progress ^ 2.2) * 68)
		yawAngle += math.rad(spinRate * 0.25)

		local nextX = root.Position.X + walkDir.X * speedMul * dt
		local nextZ = root.Position.Z + walkDir.Z * speedMul * dt
		local nextY = getGroundedY(root.Position.Y)
		root.CFrame = CFrame.new(nextX, nextY, nextZ) * CFrame.Angles(0, yawAngle, 0)
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		updateDetonateFx(progress, os.clock())
	end

	if warning then
		warning:Destroy()
	end
	cleanupDetonate()

	local explosionCFrame = CFrame.new(root.Position.X, getGroundedY(root.Position.Y), root.Position.Z) * root.CFrame.Rotation
	local center = explosionCFrame.Position
	endCinema()
	shake(1.2, 0.35)
	boom(center, 40)

	local gPos, gMat, gCol = sampleGroundAt(center, { char, killbotFolder })
	eruptGround(gPos, gMat, gCol, 20)
	spawnMuzzleSparks(center, Vector3.new(0, 1, 0), Color3.fromRGB(255, 130, 30))

	for _ = 1, 8 do
		boom(center + Vector3.new(math.random(-18, 18), math.random(-3, 12), math.random(-18, 18)), 12)
	end

	for _, info in { { 80, 0.6, Color3.fromRGB(255, 240, 200) }, { 55, 1.1, Color3.fromRGB(255, 100, 20) } } do
		local wave = Instance.new("Part")
		wave.Shape = Enum.PartType.Ball
		wave.Material = Enum.Material.Neon
		wave.Color = info[3]
		wave.Size = Vector3.one * 4
		wave.Position = center
		wave.Anchored, wave.CanCollide, wave.CanQuery, wave.CanTouch = true, false, false, false
		wave.Parent = workspace
		TweenService:Create(wave, TweenInfo.new(info[2], Enum.EasingStyle.Quad), {
			Size = Vector3.one * info[1],
			Transparency = 1,
		}):Play()
		Debris:AddItem(wave, info[2])
	end

	local targets = {}
	for _, item in workspace:GetDescendants() do
		local model = item:IsA("Humanoid") and item.Parent
		local otherRoot = getRootPart(model)
		if otherRoot and model ~= char and item.Health > 0 and (otherRoot.Position - center).Magnitude <= 40 then
			table.insert(targets, model)
		end
	end

	isDetonating = false
	for _, model in targets do
		if not char.Parent or player.Character ~= char then break end
		strike(model, explosionCFrame, 1.85, DETONATE_STRIKE_LINGER)
	end

	if char.Parent and player.Character == char and root.Parent then
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		char:PivotTo(explosionCFrame)
		root.Anchored = false
		hum.PlatformStand = false
		hum.AutoRotate = true
		if hum:GetState() == Enum.HumanoidStateType.Physics then
			hum:ChangeState(Enum.HumanoidStateType.GettingUp)
		end
		restoreNormalCamera(hum)
		safePositionCFrame = explosionCFrame
		lastFlingRecover = os.clock()
		playSound("Return", root)
	end
end

function abilities.Propel(approvedSpot)
	local char, hum, root = body()
	if not char or not hum or not root or isPropelling or isDetonating then return end
	isPropelling = true

	local targetSpot = typeof(approvedSpot) == "Vector3" and approvedSpot or computePropelLandingSpot(root)
	clearPropelIndicator()

	local wasInFlight = flight ~= nil
	if wasInFlight and flight then
		cancelFlightRagdoll = true
		flight()
	end

	root.Anchored = false
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	hum.PlatformStand = true
	hum:ChangeState(Enum.HumanoidStateType.Physics)
	playSound("PropelWindup", root)
	spawnMuzzleSparks(root.Position - Vector3.new(0, 1.2, 0), Vector3.new(0, -1, 0), Color3.fromRGB(255, 105, 30))

	local bodyVel = Instance.new("BodyVelocity")
	bodyVel.MaxForce = Vector3.new(1e7, 1e7, 1e7)
	bodyVel.Velocity = Vector3.zero
	bodyVel.Parent = root

	local startPos = root.Position
	local toTarget = targetSpot - startPos
	local flatDiff = Vector3.new(toTarget.X, 0, toTarget.Z)
	local arcHeight = math.clamp(flatDiff.Magnitude * 0.28 + 8, 8, 28)
	local flightDuration = math.clamp(flatDiff.Magnitude / 78 + 0.25, 0.35, 0.85)

	local updateThrust, destroyThrust = createJetpackThrustBeams(root, Color3.fromRGB(255, 85, 25), 95)

	local legs = getLegHeight(hum, root)
	local elapsed = 0

	while elapsed < flightDuration do
		if not char.Parent or player.Character ~= char or hum.Health <= 0 or not root.Parent then
			break
		end

		local dt = RunService.Heartbeat:Wait()
		elapsed += dt
		updateThrust(dt)

		local alpha = math.clamp(elapsed / flightDuration, 0, 1)
		local smoothAlpha = alpha * alpha * (3 - 2 * alpha)
		local arcLift = 4 * alpha * (1 - alpha) * arcHeight
		local desiredPos = startPos:Lerp(targetSpot + Vector3.new(0, legs * 0.5, 0), smoothAlpha) + Vector3.new(0, arcLift, 0)
		local desiredVel = (desiredPos - root.Position) / math.max(dt, 0.008)
		bodyVel.Velocity = bodyVel.Velocity:Lerp(desiredVel, math.clamp(dt * 18, 0, 1))
	end

	destroyThrust()
	if bodyVel and bodyVel.Parent then
		bodyVel.Velocity = Vector3.zero
		bodyVel:Destroy()
	end

	if not char.Parent or player.Character ~= char or hum.Health <= 0 or not root.Parent then
		if hum and hum.Parent then
			hum.PlatformStand = false
			restoreNormalCamera(hum)
		end
		isPropelling = false
		clearPropelIndicator()
		return
	end

	local groundPos, mat, color = sampleGroundAt(targetSpot, { char, killbotFolder })
	local landingSpot = CFrame.new(groundPos + Vector3.new(0, legs + 0.15, 0)) * root.CFrame.Rotation
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	char:PivotTo(landingSpot)
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero

	hum.PlatformStand = false
	if hum.Health > 0 then
		hum:ChangeState(Enum.HumanoidStateType.GettingUp)
	end
	restoreNormalCamera(hum)

	playSound("PropelCrash", root)
	shake(0.25, 0.18)
	spawnPropelLandingEffects(groundPos, mat, color)

	local targets = {}
	for _, item in workspace:GetDescendants() do
		local model = item:IsA("Humanoid") and item.Parent
		local otherRoot = getRootPart(model)
		if otherRoot and model ~= char and item.Health > 0 and (otherRoot.Position - groundPos).Magnitude <= PROPEL_RADIUS then
			table.insert(targets, model)
		end
	end

	local finalSpot = landingSpot
	isPropelling = false
	clearPropelIndicator()

	for _, model in targets do
		if not char.Parent or player.Character ~= char then break end
		strike(model, finalSpot, 1.25, TELEPORT_LINGER_TIME)
	end

	if char.Parent and player.Character == char and root.Parent then
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		char:PivotTo(finalSpot)
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		restoreNormalCamera(hum)
		safePositionCFrame = finalSpot
		lastFlingRecover = os.clock()
	end
end

local function launchPropelNow(root)
	local chosenSpot = propelTargetPos or computePropelLandingSpot(root)
	clearPropelIndicator()
	local now = os.clock()
	cooldowns["Propel"] = now + COOLDOWN.Propel
	readyAt.Propel = { now + COOLDOWN.Propel, COOLDOWN.Propel }
	task.spawn(function()
		abilities.Propel(chosenSpot)
	end)
end

local function triggerAbility(name)
	if not isEnabled() then return end
	local ability = abilities[name]
	local _, _, root = body()
	if not ability or not root or root.Anchored then return end
	if name == "Eject" then
		local clickedBot = findClickedKillbotWithinRange(root)
		if clickedBot then
			selfDestructKillbot(clickedBot)
			return
		end
	end
	if name == "Detonate" and (isDetonating or activeStrikes > 0 or isPropelling) then return end
	if name == "Propel" then
		if isPropelling or activeStrikes > 0 or isDetonating then return end
		local now = os.clock()
		if now < (cooldowns["Propel"] or 0) then return end

		if not propelAiming or (now - propelPreviewOpenedAt) >= PROPEL_PREVIEW_TIMEOUT then
			beginPropelPreview()
			return
		end

		launchPropelNow(root)
		return
	end

	local now = os.clock()
	if now < (cooldowns[name] or 0) then return end
	cooldowns[name] = now + COOLDOWN[name]
	readyAt[name] = { now + COOLDOWN[name], COOLDOWN[name] }

	task.spawn(function()
		ability(name == "Eject" and aimPoint() or nil)
	end)
end

---------------- SELF-FLING DETECTION & REPOSITION
local function isPlayerBeingFlung(hum, root)
	local speed = root.AssemblyLinearVelocity.Magnitude
	local spin = root.AssemblyAngularVelocity.Magnitude
	local inPhysicsState = hum:GetState() == Enum.HumanoidStateType.Physics
	return speed >= FLING_DETECT_SPEED or spin >= FLING_DETECT_SPIN or (inPhysicsState and speed > 100)
end

RunService.Heartbeat:Connect(function()
	local char, hum, root = body()
	if not char or not hum or not root then return end

	if activeStrikes > 0 or isPropelling or root.Anchored or flight ~= nil or isDetonating then
		return
	end

	local now = os.clock()
	if isPlayerBeingFlung(hum, root) then
		if safePositionCFrame and (now - lastFlingRecover) >= FLING_RECOVER_COOLDOWN then
			lastFlingRecover = now
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
			char:PivotTo(safePositionCFrame)
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
			if hum:GetState() == Enum.HumanoidStateType.Physics then
				hum:ChangeState(Enum.HumanoidStateType.GettingUp)
			end
			playSound("Return", root)
		end
	else
		local state = hum:GetState()
		if state ~= Enum.HumanoidStateType.Physics and state ~= Enum.HumanoidStateType.FallingDown then
			safePositionCFrame = root.CFrame
		end
	end
end)

---------------- INPUTS, MOVEMENT & UI
local keys = {
	Eject = Enum.UserInputType.MouseButton1,
	Flight = Enum.KeyCode.Q,
	Deploy = Enum.KeyCode.E,
	Detonate = Enum.KeyCode.R,
	Propel = Enum.KeyCode.F,
}

for name, key in keys do
	ContextActionService:BindAction(name, function(_, state)
		if state == Enum.UserInputState.Begin then
			triggerAbility(name)
		end
		return name == "Eject" and Enum.ContextActionResult.Pass or Enum.ContextActionResult.Sink
	end, true, key)
	ContextActionService:SetTitle(name, name)
end

ContextActionService:BindAction("Sprint", function(_, state)
	sprinting = state == Enum.UserInputState.Begin
	return Enum.ContextActionResult.Sink
end, true, Enum.KeyCode.LeftShift)
ContextActionService:SetTitle("Sprint", "Sprint")

RunService.Heartbeat:Connect(function()
	local char, hum, root = body()
	if not char or not hum or not isEnabled() then return end

	if os.clock() < slowUntil then
		hum.WalkSpeed = WALK_SPEED * 0.3
	else
		hum.WalkSpeed = sprinting and SPRINT_SPEED or WALK_SPEED
	end

	if root then
		local horizSpeed = Vector3.new(root.AssemblyLinearVelocity.X, 0, root.AssemblyLinearVelocity.Z).Magnitude
		local moving = hum.MoveDirection.Magnitude > 0.05 or horizSpeed > 1.5
		setLocomotion(moving and "WalkRun" or "Idle")

		local now = os.clock()
		local free = not root.Anchored and flight == nil and activeStrikes == 0 and not isPropelling and not isDetonating
		local dustInterval = sprinting and 0.08 or 0.16
		if free and moving and math.abs(root.AssemblyLinearVelocity.Y) < 4 and (now - lastMoveDustAt) >= dustInterval then
			lastMoveDustAt = now
			spawnMovementDust(char, hum, root, sprinting)
		end
	end
end)

player.CharacterAdded:Connect(function(char)
	sprinting = false
	isDetonating = false
	activeStrikes = 0
	isPropelling = false
	cancelFlightRagdoll = false
	safePositionCFrame = nil
	clearPropelIndicator()
	if flight then
		flight()
	end
	stopDetonateAnimation()
	endCinema()
	restoreNormalCamera(char:FindFirstChildOfClass("Humanoid"))
	loadCharacterAnimations(char)
	task.spawn(movementSounds, char)
end)

if player.Character then
	loadCharacterAnimations(player.Character)
	task.spawn(movementSounds, player.Character)
end

local ICONS = {
	Eject = "89229102690080",
	Flight = "100855800683487",
	Deploy = "127291913823933",
	Detonate = "98349730575116",
	Propel = "79164681608145",
}
local MOVES = {
	{ "Eject", "" },
	{ "Flight", "" },
	{ "Deploy", "" },
	{ "Detonate", "" },
	{ "Propel", "F" },
}

local bar = Instance.new("ScreenGui")
bar.Name = "KilldroidMoves"
bar.ResetOnSpawn = false
bar.Parent = player:WaitForChild("PlayerGui")

local holder = Instance.new("Frame")
holder.AnchorPoint = Vector2.new(0.5, 1)
holder.Position = UDim2.new(0.5, 0, 1, -90)
holder.Size = UDim2.fromOffset(#MOVES * 88 - 8, 80)
holder.BackgroundTransparency = 1
holder.Parent = bar

local function makeLabel(parent, value, size, position, textSize)
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size, label.Position = size, position
	label.Text = value
	label.TextSize = textSize
	label.Font = Enum.Font.GothamBold
	label.TextColor3 = Color3.new(1, 1, 1)
	label.TextStrokeTransparency = 0.3
	label.Parent = parent
	return label
end

local boxes = {}
for index, move in MOVES do
	local name, key = move[1], move[2]
	local box = Instance.new("Frame")
	box.Size = UDim2.fromOffset(80, 80)
	box.Position = UDim2.fromOffset((index - 1) * 88, 0)
	box.BackgroundColor3 = Color3.fromRGB(30, 30, 35)
	box.BorderSizePixel = 0
	box.Parent = holder

	local icon = Instance.new("ImageLabel")
	icon.Size = UDim2.fromScale(1, 1)
	icon.BackgroundTransparency = 1
	icon.Image = ICONS[name] ~= "" and `rbxthumb://type=Asset&id={ICONS[name]}&w=150&h=150` or ""
	icon.Parent = box

	local shade = Instance.new("Frame")
	shade.BackgroundColor3 = Color3.new(0, 0, 0)
	shade.BackgroundTransparency = 0.35
	shade.BorderSizePixel = 0
	shade.AnchorPoint = Vector2.new(0, 1)
	shade.Position = UDim2.fromScale(0, 1)
	shade.Visible = false
	shade.Parent = box

	if key ~= "" then
		local keyLabel = makeLabel(box, key, UDim2.fromOffset(22, 18), UDim2.fromOffset(4, 2), 14)
		keyLabel.TextXAlignment = Enum.TextXAlignment.Left
	end
	makeLabel(box, name, UDim2.new(1, 0, 0, 18), UDim2.new(0, 0, 1, -19), 13)
	local timer = makeLabel(box, "", UDim2.fromScale(1, 1), UDim2.new(), 26)
	if name == "Deploy" then
		boxes.count = makeLabel(box, "0/4", UDim2.fromOffset(36, 18), UDim2.new(1, -38, 0, 2), 14)
	end
	boxes[name] = { shade = shade, timer = timer }
end

RunService.RenderStepped:Connect(function()
	bar.Enabled = isEnabled()
	if boxes.count then
		boxes.count.Text = `{player:GetAttribute("Killbots") or 0}/4`
	end
	for _, move in MOVES do
		local box, state = boxes[move[1]], readyAt[move[1]]
		local left = state and state[1] - os.clock() or 0
		box.shade.Visible = left > 0
		box.shade.Size = UDim2.fromScale(1, state and math.clamp(left / state[2], 0, 1) or 0)
		box.timer.Text = left > 0 and string.format("%.1f", left) or ""
	end
end)

-- Killdroid Info & Controls GUI (Separate LocalScript)
-- Place in: StarterPlayer > StarterPlayerScripts

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local gui = Instance.new("ScreenGui")
gui.Name = "KilldroidInfoGui"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = playerGui

local expandedSize = UDim2.fromOffset(396, 86)
local collapsedSize = UDim2.fromOffset(396, 22)

-- Positioned right below the moveset bar (which sits at Y = 1, -90 with height 80)
local panel = Instance.new("Frame")
panel.Name = "MainPanel"
panel.AnchorPoint = Vector2.new(0.5, 0)
panel.Position = UDim2.new(0.5, 0, 1, -82)
panel.Size = collapsedSize
panel.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
panel.BackgroundTransparency = 0.08
panel.BorderSizePixel = 0
panel.Active = true
panel.Parent = gui

local panelCorner = Instance.new("UICorner")
panelCorner.CornerRadius = UDim.new(0, 6)
panelCorner.Parent = panel

local panelStroke = Instance.new("UIStroke")
panelStroke.Color = Color3.fromRGB(185, 25, 25)
panelStroke.Thickness = 1.5
panelStroke.Parent = panel

-- Top drag bar + minimize toggle
local header = Instance.new("Frame")
header.Name = "Header"
header.Size = UDim2.new(1, 0, 0, 22)
header.BackgroundColor3 = Color3.fromRGB(18, 0, 0)
header.BorderSizePixel = 0
header.Active = true
header.Parent = panel

local headerCorner = Instance.new("UICorner")
headerCorner.CornerRadius = UDim.new(0, 6)
headerCorner.Parent = header

local titleLabel = Instance.new("TextLabel")
titleLabel.Name = "TitleLabel"
titleLabel.BackgroundTransparency = 1
titleLabel.Position = UDim2.fromOffset(8, 0)
titleLabel.Size = UDim2.new(1, -34, 1, 0)
titleLabel.Font = Enum.Font.GothamBold
titleLabel.Text = "Killdroid moveset: made by (ilikeruiningevents)"
titleLabel.TextColor3 = Color3.fromRGB(255, 45, 45)
titleLabel.TextSize = 12
titleLabel.TextXAlignment = Enum.TextXAlignment.Left
titleLabel.TextTruncate = Enum.TextTruncate.AtEnd
titleLabel.Parent = header

local minimizeBtn = Instance.new("TextButton")
minimizeBtn.Name = "MinimizeButton"
minimizeBtn.AnchorPoint = Vector2.new(1, 0.5)
minimizeBtn.Position = UDim2.new(1, -4, 0.5, 0)
minimizeBtn.Size = UDim2.fromOffset(18, 16)
minimizeBtn.BackgroundColor3 = Color3.fromRGB(45, 0, 0)
minimizeBtn.BorderSizePixel = 0
minimizeBtn.Font = Enum.Font.GothamBold
minimizeBtn.Text = "+"
minimizeBtn.TextColor3 = Color3.fromRGB(255, 55, 55)
minimizeBtn.TextSize = 14
minimizeBtn.Parent = header

local minCorner = Instance.new("UICorner")
minCorner.CornerRadius = UDim.new(0, 4)
minCorner.Parent = minimizeBtn

-- Body container for controls and feature lines (starts hidden while minimized)
local bodyFrame = Instance.new("Frame")
bodyFrame.Name = "Body"
bodyFrame.BackgroundTransparency = 1
bodyFrame.Position = UDim2.fromOffset(8, 25)
bodyFrame.Size = UDim2.new(1, -16, 1, -28)
bodyFrame.Visible = false
bodyFrame.Parent = panel

local layout = Instance.new("UIListLayout")
layout.FillDirection = Enum.FillDirection.Vertical
layout.Padding = UDim.new(0, 3)
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Parent = bodyFrame

local controlsLabel = Instance.new("TextLabel")
controlsLabel.Name = "ControlsLabel"
controlsLabel.LayoutOrder = 1
controlsLabel.BackgroundTransparency = 1
controlsLabel.Size = UDim2.new(1, 0, 0, 30)
controlsLabel.Font = Enum.Font.GothamSemibold
controlsLabel.Text = "controls: shift - sprint m1 - eject q - flight r - detonate f - propel e - deploy"
controlsLabel.TextColor3 = Color3.fromRGB(255, 45, 45)
controlsLabel.TextSize = 12
controlsLabel.TextWrapped = true
controlsLabel.TextXAlignment = Enum.TextXAlignment.Left
controlsLabel.TextYAlignment = Enum.TextYAlignment.Top
controlsLabel.Parent = bodyFrame

local featureLabel = Instance.new("TextLabel")
featureLabel.Name = "FeatureLabel"
featureLabel.LayoutOrder = 2
featureLabel.BackgroundTransparency = 1
featureLabel.Size = UDim2.new(1, 0, 0, 20)
featureLabel.Font = Enum.Font.GothamSemibold
featureLabel.Text = "feature: tap killbots from within 10 studs to destroy them"
featureLabel.TextColor3 = Color3.fromRGB(255, 45, 45)
featureLabel.TextSize = 12
featureLabel.TextWrapped = true
featureLabel.TextXAlignment = Enum.TextXAlignment.Left
featureLabel.TextYAlignment = Enum.TextYAlignment.Top
featureLabel.Parent = bodyFrame

-- Minimize / expand behavior (starts minimized)
local minimized = true

minimizeBtn.MouseButton1Click:Connect(function()
	minimized = not minimized
	bodyFrame.Visible = not minimized
	minimizeBtn.Text = minimized and "+" or "-"
	panel.Size = minimized and collapsedSize or expandedSize
end)

-- Smooth dragging via mouse or touch on the header
local dragging = false
local dragInput = nil
local dragStart = Vector2.zero
local startPos = panel.Position

header.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		dragging = true
		dragInput = input
		dragStart = Vector2.new(input.Position.X, input.Position.Y)
		startPos = panel.Position

		input.Changed:Connect(function()
			if input.UserInputState == Enum.UserInputState.End then
				dragging = false
			end
		end)
	end
end)

header.InputChanged:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
		dragInput = input
	end
end)

UserInputService.InputChanged:Connect(function(input)
	if dragging and input == dragInput then
		local delta = Vector2.new(input.Position.X, input.Position.Y) - dragStart
		panel.Position = UDim2.new(
			startPos.X.Scale,
			startPos.X.Offset + delta.X,
			startPos.Y.Scale,
			startPos.Y.Offset + delta.Y
		)
	end
end)
