extends Control


func render(model: Dictionary) -> void:
	_render_meter(%Health, %HealthValue, model.get("health", 0), model.get("health_max", 0))
	_render_meter(%Stamina, %StaminaValue, model.get("stamina", 0), model.get("stamina_max", 0))
	_render_text(%Title, model.get("title", ""))
	_render_text(%Teammate, model.get("teammate", ""))
	_render_text(%Tool, model.get("tool", ""))
	_render_text(%Target, model.get("target", ""))
	_render_text(%Prompt, model.get("prompt", ""))
	_render_text(%Goal, model.get("goal", ""))
	_render_text(%Feedback, model.get("feedback", ""))
	%Guidance.visible = %Target.visible or %Prompt.visible or %Feedback.visible


func _render_meter(bar: ProgressBar, caption: Label, current: float, maximum: float) -> void:
	bar.max_value = maximum if maximum > 0.0 else 1.0
	bar.value = current if maximum > 0.0 else 0.0
	caption.text = "%s / %s" % [String.num(current, 2), String.num(maximum, 2)]


func _render_text(label: Label, value: String) -> void:
	label.text = value
	label.visible = not value.is_empty()
