output "alb_dns_name"    { value = aws_lb.app.dns_name }
output "alb_arn"         { value = aws_lb.app.arn }
output "asg_name"        { value = aws_autoscaling_group.app.name }
output "target_group_arn" { value = aws_lb_target_group.app.arn }
output "log_group_name"  { value = aws_cloudwatch_log_group.app.name }
