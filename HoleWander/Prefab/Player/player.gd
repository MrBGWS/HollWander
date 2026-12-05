#主角色控制脚本
extends CharacterBody3D

@export var voxel_terrain : VoxelTerrain

@onready var voxel_tool : VoxelTool = voxel_terrain.get_voxel_tool()

const SPEED = 5.0
const JUMP_VELOCITY = 4.5

#渲染体部分
@onready var renderPart = $RenderPart
#转向速度
var rotate_speed = 0.1

func _physics_process(delta: float) -> void:
    # Add the gravity.
    if not is_on_floor():
        velocity += get_gravity() * delta

    # Handle jump.
    if Input.is_action_just_pressed("ui_accept") and is_on_floor():
        velocity.y = JUMP_VELOCITY

    # Get the input direction and handle the movement/deceleration.
    # As good practice, you should replace UI actions with custom gameplay actions.
    var input_dir := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
    var direction := (transform.basis * Vector3(input_dir.x, 0, input_dir.y)).normalized()
    #移动方向由相机方向做基准
    direction = direction.rotated(Vector3.UP, get_viewport().get_camera_3d().global_rotation.y)
    
    
    if direction:
        velocity.x = direction.x * SPEED
        velocity.z = direction.z * SPEED
        #模型碰撞体转向
        var diff = angle_difference(renderPart.global_rotation.y, get_viewport().get_camera_3d().global_rotation.y)
        renderPart.global_rotation.y += sign(diff) * rotate_speed if abs(sign(diff) * rotate_speed) < abs(diff) else diff
        #$CollisionShape3D.global_rotation.y = move_toward($CollisionShape3D.global_rotation.y ,get_viewport().get_camera_3d().global_rotation.y, rotate_speed)
        
    else:
        velocity.x = move_toward(velocity.x, 0, SPEED)
        velocity.z = move_toward(velocity.z, 0, SPEED)

    move_and_slide()
    
    #挖掘voxel相关代码
    if Input.is_action_just_pressed("left_click"):
        voxel_tool.mode = VoxelTool.MODE_REMOVE
        voxel_tool.do_sphere($ForwardSpringArm/ForwardMarker.global_position, 2.0)
    
    #填补voxel的相关代码
    if Input.is_action_just_pressed("right_click"):
        voxel_tool.mode = VoxelTool.MODE_ADD
        voxel_tool.do_sphere($ForwardSpringArm/ForwardMarker.global_position, 2.0)
