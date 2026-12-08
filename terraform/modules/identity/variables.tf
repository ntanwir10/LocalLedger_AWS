variable "name" {
  description = "Resource name prefix for this environment."
  type        = string
}

variable "web_url" {
  description = "Public site URL without a trailing slash, used for the OAuth callback and logout."
  type        = string
}

variable "deletion_protection" {
  description = "Protect the user pool against accidental deletion."
  type        = bool
  default     = false
}
