resource "azurerm_service_plan" "logic_app_plan" {
  name                = trimspace(var.app_service_plan_name)
  location            = var.logic_app_location
  resource_group_name = trimspace(var.logic_app_resource_group_name)
  os_type             = var.app_service_plan_os_type
  sku_name            = var.app_service_plan_sku_name
  tags                = var.tags
}
resource "azurerm_logic_app_standard" "standard_logic_app" {
  name                       = trimspace(var.logic_app_name)
  location                   = var.logic_app_location
  resource_group_name        = trimspace(var.logic_app_resource_group_name)
  app_service_plan_id        = azurerm_service_plan.logic_app_plan.id
  storage_account_name       = var.storage_account_name
  storage_account_access_key = var.storage_account_access_key
  app_settings = merge({
    APP_KIND                     = "workflowApp"
    FUNCTIONS_EXTENSION_VERSION  = var.logic_app_runtime_version
    FUNCTIONS_WORKER_RUNTIME     = "node"
    WEBSITE_NODE_DEFAULT_VERSION = "~18"
  }, var.app_settings)
  https_only              = var.https_only
  client_affinity_enabled = var.client_affinity_enabled
  version                 = var.logic_app_runtime_version
  tags                    = var.tags
  identity {
    type = var.identity_type
  }
}
resource "terraform_data" "workflow_zip_deploy" {
  count = var.deploy_workflow ? 1 : 0
  triggers_replace = [
    sha256(jsonencode(var.workflow_files)),
    azurerm_logic_app_standard.standard_logic_app.id
  ]
  input = {
    files_b64           = base64encode(jsonencode(var.workflow_files))
    content_hash        = sha256(jsonencode(var.workflow_files))
    logic_app_name      = azurerm_logic_app_standard.standard_logic_app.name
    resource_group_name = azurerm_logic_app_standard.standard_logic_app.resource_group_name
  }
  provisioner "local-exec" {
    interpreter = ["PowerShell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command"]
    command     = <<EOT
$ErrorActionPreference = 'Stop'
$filesJson = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String('${self.input.files_b64}'))
$files = $filesJson | ConvertFrom-Json
$root = Join-Path $env:TEMP "logicapp-standard-${self.input.logic_app_name}-${self.input.content_hash}"
$zip = "$root.zip"
if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
New-Item -ItemType Directory -Path $root -Force | Out-Null
foreach ($property in $files.PSObject.Properties) {
  $target = Join-Path $root $property.Name
  $directory = Split-Path -Path $target -Parent
  if (-not (Test-Path -LiteralPath $directory)) { New-Item -ItemType Directory -Path $directory -Force | Out-Null }
  Set-Content -Path $target -Value $property.Value -Encoding UTF8
}
Compress-Archive -Path (Join-Path $root '*') -DestinationPath $zip -Force
az webapp deployment source config-zip --resource-group '${self.input.resource_group_name}' --name '${self.input.logic_app_name}' --src $zip
EOT
  }
  depends_on = [azurerm_logic_app_standard.standard_logic_app]
}
