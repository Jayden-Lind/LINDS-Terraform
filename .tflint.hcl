plugin "terraform" {
  enabled = true
  preset  = "all"
}

# The files of a module have the name of what they hold. There is no main.tf.
rule "terraform_standard_module_structure" {
  enabled = false
}
