extends SpringArm3D
@onready var cameraSpringArm = $"../CameraSpringArm"
#朝向相机面对的角度
func _process(delta: float) -> void:
    print("-cameraSpringArm.global_transform.basis.z:", -cameraSpringArm.global_transform.basis.z)
    look_at(cameraSpringArm.global_transform.basis.z, Vector3.UP)
