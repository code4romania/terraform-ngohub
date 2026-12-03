# Plans the ecs-service module alone with a mocked provider: ECS Exec needs a task role, or ECS
# refuses UpdateService ("a valid taskRoleArn is not being used", Terrakube staging job 686).
# Runs on Terraform 1.9.8 like the workspace: terraform init -backend=false && terraform test

mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_region" {
    defaults = { name = "eu-west-1", region = "eu-west-1" }
  }
  mock_data "aws_ecs_cluster" {
    defaults = { arn = "arn:aws:ecs:eu-west-1:123456789012:cluster/test" }
  }
}

variables {
  name                        = "svc"
  container_port              = 80
  log_group_name              = "logs"
  image_repo                  = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/repo"
  image_tag                   = "1.0.0"
  container_memory_hard_limit = 1024
  container_memory_soft_limit = 512
  cluster_name                = "test"
  min_capacity                = 1
  max_capacity                = 1
}

run "exec_off_has_no_task_role" {
  command = plan
  module {
    source = "./modules/ecs-service"
  }

  assert {
    condition     = length(aws_iam_role.ecs_exec_task_role) == 0 && aws_ecs_task_definition.this.task_role_arn == ""
    error_message = "a task role without ECS Exec (the task definition would change for nothing)"
  }
}

run "exec_on_gets_a_task_role_with_ssm" {
  command = plan
  module {
    source = "./modules/ecs-service"
  }

  variables {
    enable_execute_command = true
  }

  assert {
    condition     = aws_ecs_service.this.enable_execute_command && length(aws_iam_role.ecs_exec_task_role) == 1
    error_message = "ECS Exec without a task role: ECS refuses the service update"
  }
  assert {
    condition     = [for p in aws_iam_role.ecs_exec_task_role[0].inline_policy : p.name] == ["SSMPolicy"]
    error_message = "the task role lacks the ssmmessages policy"
  }
}

run "exec_on_keeps_a_given_task_role" {
  command = plan
  module {
    source = "./modules/ecs-service"
  }

  variables {
    enable_execute_command = true
    task_role_arn          = "arn:aws:iam::123456789012:role/given"
  }

  assert {
    condition     = length(aws_iam_role.ecs_exec_task_role) == 0 && aws_ecs_task_definition.this.task_role_arn == "arn:aws:iam::123456789012:role/given"
    error_message = "the given task role was replaced"
  }
}
