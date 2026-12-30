--!strict
local TweenService = game:GetService("TweenService")

local Ui = {}

Ui.RED = Color3.fromRGB(229, 9, 20)
Ui.BACK = Color3.fromRGB(20, 20, 20)
Ui.WHITE = Color3.new(1, 1, 1)
Ui.GREY = Color3.fromRGB(179, 179, 179)

Ui.FONT = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.Medium)
Ui.BOLD = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.ExtraBold)
-- robloxs own icon font, the text is the name of the icon
local ICONS = Font.new("rbxasset://LuaPackages/Packages/_Index/BuilderIcons/BuilderIcons/BuilderIcons.json", Enum.FontWeight.Bold)

function Ui.make(class: string, parent: Instance?, props: { [string]: any }): any
	local instance: any = Instance.new(class)
	if instance:IsA("GuiObject") then
		instance.BorderSizePixel = 0
		instance.BackgroundColor3 = Ui.WHITE
	end
	if instance:IsA("GuiButton") then
		instance.AutoButtonColor = false
	end
	for name, value in props do
		instance[name] = value
	end
	instance.Parent = parent
	return instance
end

function Ui.text(parent: Instance, text: string, size: number, props: { [string]: any }): TextLabel
	local label = Ui.make("TextLabel", parent, {
		BackgroundTransparency = 1,
		FontFace = Ui.FONT,
		Text = text,
		TextSize = size,
		TextColor3 = Ui.WHITE,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	})
	for name, value in props do
		label[name] = value
	end
	return label
end

function Ui.icon(parent: Instance, name: string, size: number, props: { [string]: any }): TextLabel
	local label = Ui.text(parent, name, size, {
		Name = "Icon",
		FontFace = ICONS,
		Size = UDim2.fromOffset(size, size),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextTruncate = Enum.TextTruncate.None,
	})
	for key, value in props do
		(label :: any)[key] = value
	end
	return label
end

function Ui.tween(instance: Instance, props: { [string]: any }, seconds: number?)
	TweenService:Create(instance, TweenInfo.new(seconds or 0.18, Enum.EasingStyle.Quad), props):Play()
end

-- see through on one side, solid on the other
function Ui.fade(parent: Instance, color: Color3, rotation: number, from: number, to: number, props: { [string]: any }): Frame
	local frame = Ui.make("Frame", parent, { Name = "Fade", BackgroundColor3 = color })
	for name, value in props do
		frame[name] = value
	end
	Ui.make("UIGradient", frame, { Rotation = rotation, Transparency = NumberSequence.new(from, to) })
	return frame
end

-- gets a lil bigger when u point at it. selection is the same thing but for controllers
function Ui.grow(button: GuiButton, target: Instance, amount: number)
	local scale = Ui.make("UIScale", target, {})
	local function set(value: number)
		return function()
			Ui.tween(scale, { Scale = value }, 0.12)
		end
	end
	button.MouseEnter:Connect(set(amount))
	button.MouseLeave:Connect(set(1))
	button.SelectionGained:Connect(set(amount))
	button.SelectionLost:Connect(set(1))
end

function Ui.button(parent: Instance, icon: string, text: string, light: boolean, props: { [string]: any }): TextButton
	local color = if light then Color3.new(0, 0, 0) else Ui.WHITE
	local button = Ui.make("TextButton", parent, {
		Text = "",
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 60),
		BackgroundColor3 = if light then Ui.WHITE else Color3.fromRGB(109, 109, 110),
		BackgroundTransparency = if light then 0 else 0.3,
	})
	for name, value in props do
		button[name] = value
	end
	Ui.make("UICorner", button, { CornerRadius = UDim.new(0, 6) })
	Ui.make("UIPadding", button, { PaddingLeft = UDim.new(0, 26), PaddingRight = UDim.new(0, 30) })
	Ui.make("UIListLayout", button, {
		FillDirection = Enum.FillDirection.Horizontal,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 14),
	})
	Ui.icon(button, icon, 32, { TextColor3 = color, LayoutOrder = 1 })
	Ui.text(button, text, 28, {
		Name = "Label",
		FontFace = Ui.BOLD,
		TextColor3 = color,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromScale(0, 1),
		TextTruncate = Enum.TextTruncate.None,
		LayoutOrder = 2,
	})
	local normal = button.BackgroundTransparency
	button.MouseEnter:Connect(function()
		Ui.tween(button, { BackgroundTransparency = if light then 0.25 else 0.55 })
	end)
	button.MouseLeave:Connect(function()
		Ui.tween(button, { BackgroundTransparency = normal })
	end)
	return button
end

function Ui.spinner(parent: Instance): Frame
	local ring = Ui.make("Frame", parent, {
		Name = "Spinner",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(84, 84),
		BackgroundTransparency = 1,
	})
	Ui.make("UICorner", ring, { CornerRadius = UDim.new(1, 0) })
	local stroke = Ui.make("UIStroke", ring, { Color = Ui.RED, Thickness = 7 })
	local gradient = Ui.make("UIGradient", stroke, { Transparency = NumberSequence.new(0, 1) })
	TweenService:Create(gradient, TweenInfo.new(0.9, Enum.EasingStyle.Linear, Enum.EasingDirection.In, -1), { Rotation = 360 }):Play()
	return ring
end

-- everything inside is laid out like the screen is 900 tall, this shrinks or grows it to fit
-- it stops at 0.6 on phones cause any smaller and u cant read it or hit the buttons
function Ui.root(gui: ScreenGui, onResize: ((width: number, height: number) -> ())?): Frame
	local root = Ui.make("Frame", gui, { Name = "Root", BackgroundTransparency = 1 })
	local scale = Ui.make("UIScale", root, {})
	local function resize()
		local size = gui.AbsoluteSize
		if size.Y < 1 then
			return
		end
		scale.Scale = math.clamp(size.Y / 900, 0.6, 3)
		root.Size = UDim2.fromOffset(size.X / scale.Scale, size.Y / scale.Scale)
		if onResize then
			onResize(root.Size.X.Offset, root.Size.Y.Offset)
		end
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)
	task.defer(resize)
	return root
end

function Ui.clock(seconds: number): string
	local hours, minutes = seconds // 3600, seconds % 3600 // 60
	if hours > 0 then
		return string.format("%d:%02d:%02d", hours, minutes, seconds % 60)
	end
	return string.format("%d:%02d", minutes, seconds % 60)
end

function Ui.length(seconds: number): string
	if seconds >= 3600 then
		return string.format("%dh %dm", seconds // 3600, seconds % 3600 // 60)
	end
	return if seconds >= 60 then `{seconds // 60}m` else `{seconds // 1}s`
end

return Ui
