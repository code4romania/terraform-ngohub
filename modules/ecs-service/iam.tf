### IAM resources
data "aws_iam_policy_document" "ecs_task_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "ecs_secret_policy" {
  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = var.allowed_secrets
  }
}

data "aws_iam_policy_document" "ssm_policy" {
  statement {
    actions = [
      "ssmmessages:CreateControlChannel",
      "ssmmessages:CreateDataChannel",
      "ssmmessages:OpenControlChannel",
      "ssmmessages:OpenDataChannel"
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role" "ecs_task_execution_role" {
  name               = "${var.name}-ecs-task-execution-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_task_assume.json

  dynamic "inline_policy" {
    for_each = var.allowed_secrets == null ? [] : [1]

    content {
      name   = "SecretsPolicy"
      policy = data.aws_iam_policy_document.ecs_secret_policy.json
    }
  }

  dynamic "inline_policy" {
    for_each = var.additional_policy == null ? [] : [1]

    content {
      name   = "AdditionalPolicy"
      policy = var.additional_policy
    }
  }

  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "AmazonEC2ContainerServiceforEC2Role" {
  role       = aws_iam_role.ecs_task_execution_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEC2ContainerServiceforEC2Role"
}

resource "aws_iam_role_policy_attachment" "managed_policies_attachment" {
  count      = length(var.managed_policies)
  role       = aws_iam_role.ecs_task_execution_role.name
  policy_arn = var.managed_policies[count.index]
}

# ECS Exec runs its SSM agent inside the task, so the ssmmessages permissions belong to the task
# role; ECS refuses enable_execute_command on a task definition without one.
resource "aws_iam_role" "ecs_exec_task_role" {
  count = var.enable_execute_command && var.task_role_arn == "" ? 1 : 0

  name               = "${var.name}-ecs-exec-task-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_task_assume.json

  inline_policy {
    name   = "SSMPolicy"
    policy = data.aws_iam_policy_document.ssm_policy.json
  }

  tags = var.tags
}
