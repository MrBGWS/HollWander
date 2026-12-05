extends SpringArm3D
@onready var cameraSpringArm = $"../CameraSpringArm"

# 朝向相机面对的方向（即 CameraSpringArm 的反方向）
func _process(delta: float) -> void:
    # CameraSpringArm 的 Z 轴指向后方（相机位置），取反得到前方
    var forward_dir = cameraSpringArm.global_transform.basis.z
    # look_at 需要世界坐标点，用自身位置 + 前方方向构造一个远处的目标点
    look_at(global_position + forward_dir, Vector3.UP)
