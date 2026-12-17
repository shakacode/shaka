# frozen_string_literal: true

# The test files the product exercise runs, each as its own record.
module WindowsProductTests
  START = %w[test/windows_helper_start_test.rb test/windows_command_start_test.rb
             test/evidence_windows_check_test.rb].freeze
  REVIEW = %w[test/windows_local_review_test.rb test/windows_review_lookup_test.rb
              test/doctor_windows_stop_test.rb test/windows_check_pipes_test.rb].freeze
  # Installing over an earlier install, and the startup hook that writes to agent settings.
  INSTALL = %w[test/session_hook_windows_test.rb test/session_hook_ownership_test.rb
               test/install_session_hook_test.rb test/antigravity_install_test.rb].freeze
  ALL = (START + REVIEW + INSTALL).freeze
end
