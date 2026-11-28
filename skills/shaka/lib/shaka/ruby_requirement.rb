# frozen_string_literal: true

# Loading this file checks the running Ruby, so an older Ruby stops with a fix before it
# parses code written for Ruby 3.4. Keep it parseable by any Ruby. The launcher preloads
# it with -r, and a symlinked skill path can load it twice, so a second load does nothing.
return if defined?(Shaka::RubyRequirement)

module Shaka
  # Names the Ruby Shaka needs and stops an older one.
  module RubyRequirement
    MINIMUM = '3.4'
    GUIDE = 'https://github.com/shakacode/shaka/blob/main/docs/getting-started.md#1-install-shaka'
    # The package around this skill: an installed one has its record, and a source checkout has
    # Shaka's bin/install. A copy inside another project may sit beside that project's bin/install.
    PACKAGE = File.expand_path('../../../..', __dir__)
    RECORDS = ['.shaka-install.json', '.git/shaka-install.json'].freeze

    # Stands for the Ruby the person installs; nothing here can know where it will live.
    RUBY = '/path/to/ruby-3.4/bin/ruby'

    def self.check!(version = RUBY_VERSION)
      return if (version.split('.').map(&:to_i) <=> MINIMUM.split('.').map(&:to_i)) >= 0

      installer = installer_path
      advice = installer ? rerun(installer) : remedy
      # Kernel#warn is silent under -W0, and this message is the only guidance an old Ruby gets.
      $stderr.write "Shaka needs Ruby #{MINIMUM} or newer; this Ruby is #{version}. #{advice}\n"
      exit 1
    end

    # The installers start with `#!/usr/bin/env ruby`, so PATH chose this Ruby and SHAKA_RUBY,
    # which only the helper's launcher reads, cannot help. The path stays as invoked, because
    # bin/install tells a checkout from its links by that path.
    def self.installer_path
      invoked = File.realpath($PROGRAM_NAME)
      installers = ['bin/install', 'exe/shaka-install'].map { |path| File.join(PACKAGE, path) }
      File.expand_path($PROGRAM_NAME) if installers.include?(invoked)
    rescue SystemCallError
      nil
    end

    def self.rerun(installer)
      require 'shellwords'
      words = arguments
      command = [RUBY, installer, *words].map { |word| Shellwords.escape(word) }.join(' ')
      hidden = words == ARGV ? '' : ' and CREDENTIALS with the repository credentials'
      "Install Ruby #{MINIMUM} with a version manager such as mise or rbenv, then rerun the installer " \
        "with it, replacing #{RUBY} with that Ruby's path#{hidden}: #{command}"
    end

    # Any argument or option value that starts with a URL is masked, so an abbreviated option
    # such as --repo is covered too. An absolute path never starts with a URL scheme.
    def self.arguments
      ARGV.map do |word|
        option, value = word.split('=', 2) if word.start_with?('--')
        value ? "#{option}=#{hide_credentials(value)}" : hide_credentials(word)
      end
    end

    # Install::Refusal.url, which old Ruby cannot parse: refusals are pasted into PRs, so a
    # URL's credentials become a visible placeholder.
    def self.hide_credentials(url)
      url.sub(%r{\A(https?://)[^/]*@}i, '\\1CREDENTIALS@')
         .sub(%r{\A([a-z][a-z0-9+.-]*://)[^/@]*:[^/]*@}i, '\\1CREDENTIALS@')
    end

    def self.installed?
      return true if RECORDS.any? { |path| File.exist?(File.join(PACKAGE, path)) }

      installer = File.join(PACKAGE, 'bin/install')
      File.file?(installer) && File.read(installer).include?('skills/shaka/lib/shaka')
    rescue SystemCallError
      false
    end

    # A skill copied without the installer has no installer to rerun, and its launcher used PATH.
    def self.remedy
      if installed?
        return "Install Ruby #{MINIMUM} with a version manager such as mise or rbenv, then rerun bin/install " \
               "with it, or set SHAKA_RUBY to a Ruby #{MINIMUM} interpreter."
      end

      'This copy of Shaka was not set up by its installer, so it ran the first ruby on PATH, which the ' \
        "current project or system selects. Install Shaka with the official installer (#{GUIDE}), " \
        "which records its own Ruby, or set SHAKA_RUBY to a Ruby #{MINIMUM} interpreter."
    end
  end
end

Shaka::RubyRequirement.check!
