# frozen_string_literal: true

module Shaka
  module Evaluation
    # A failed retry adds cost, but only a completed rating can fill a planned repeat.
    module RiskReplayRecords
      module_function

      def completed(records)
        slots = records.filter_map { |record| record.values_at('case', 'arm', 'repeat') if rating(record) }
        raise ArgumentError, 'Duplicate completed repeat' unless slots.uniq.size == slots.size

        slots
      end

      def rating(record)
        result = record.fetch('result')
        return if record['success'] == false
        return unless result['status'] == 'completed'

        result.dig('risk', 'rating') if RiskReplay.rated?(result)
      end

      def pinned!(plan)
        tools = plan.fetch('tools')
        raise ArgumentError, 'Missing helper or pricing snapshot' unless tools['rubrics'] && plan['rate_card']
        return if ReviewReplayFixture::SHA.match?(tools.fetch('helper')) && tools.fetch('cli') != 'UNKNOWN'

        raise ArgumentError, 'Risk replays need a clean helper revision and known CLI version'
      end

      def check_record(record, rows, plan)
        id, arm, repeat = record.values_at('case', 'arm', 'repeat')
        raise ArgumentError, 'Unexpected case' unless plan.fetch('cases').include?(id)
        raise ArgumentError, 'Unexpected repeat' unless (0...plan.fetch('repeats')).to_a.include?(repeat)
        raise ArgumentError, 'Wrong selection' unless record.fetch('selection') == plan.fetch('arms').fetch(arm)

        check_result(record, rows.fetch(id), plan)
      end

      def check_result(record, row, plan)
        return if record['success'] == false

        result = record.fetch('result')
        return unless result['status'] == 'completed'

        named = result.fetch('reviewer')
        named = named['cli'] if named.is_a?(Hash)
        return if result.fetch('head') == row.fetch('head') && named == plan.fetch('reviewer')

        raise ArgumentError, 'Wrong head or reviewer'
      end
    end

    # One directory per batch. Keep an inventory independent of the records so losing a paid
    # result cannot turn its slot back into an unattempted call.
    class RiskReplayState
      attr_reader :plan, :records

      def initialize(directory)
        @directory = directory
        @journal = File.join(directory, 'comparison.jsonl')
        @records = {}
      end

      def synchronize(mode)
        File.open(@directory) do |lock|
          raise IOError, 'Replay state is busy' unless lock.flock(mode | File::LOCK_NB)

          yield
        end
      end

      def start(comparison, options, rows)
        budget = options.slice(:scope, :budget, :cap).transform_keys(&:to_s)
        current = JSON.parse(JSON.generate(comparison))
        RiskReplayRecords.pinned!(current)
        if options[:resume]
          resume(current, budget)
          comparison[:invocation] = @plan.fetch('invocation')
          return completed(rows)
        end
        create(current, budget)
        Set.new
      end

      def save(id, digest)
        @digests[id] = digest
        persist
      end

      def read(recover: false)
        @plan, @budget, @digests = JSON.parse(File.read(@journal)) if File.exist?(@journal)
        @actual = {}
        files.each { |name| load_record(name) }
        check_inventory(recover) if @digests

        self
      end

      def checked_records(rows)
        raise ArgumentError, 'Invalid arms' unless @plan.fetch('arms').keys.sort == %w[baseline candidate]
        raise ArgumentError, 'Invalid repeats' unless (1..5).to_a.include?(@plan.fetch('repeats'))

        @records.each_value { |record| RiskReplayRecords.check_record(record, rows, @plan) }
        @records.values
      end

      private

      def create(current, budget)
        raise ArgumentError, 'Use a new state directory or --resume' if File.exist?(@journal) || files.any?

        @plan = current
        @budget = budget
        @digests = {}
        persist
      end

      def completed(rows)
        RiskReplayRecords.completed(checked_records(rows.to_h { |row| [row.fetch('id'), row] })).to_set
      end

      def files = Dir.glob('*.json', base: @directory)

      # A complete result reaches disk before the inventory changes. A crash between
      # those writes leaves an extra file, recoverable only against its settlement.
      def persist
        Tempfile.create('inventory', @directory) do |file|
          file.puts(JSON.generate([@plan, @budget, @digests]))
          file.fsync
          File.rename(file.path, @journal)
          File.open(@directory, &:fsync)
        end
      end

      def check_inventory(recover)
        raise IOError, 'Missing or changed replay records' unless @digests <= @actual
        return if recover || @actual == @digests

        raise IOError, 'Unindexed replay record. Reconcile the reservation and use --resume'
      end

      def load_record(name)
        id = File.basename(name, '.json')
        bytes = File.binread(File.join(@directory, name))
        @actual[id] = "sha256:#{Digest::SHA256.hexdigest(bytes)}"
        store_record(id, JSON.parse(bytes))
      end

      def store_record(id, record)
        raise IOError, 'Missing replay inventory' if !@digests && record.key?('success')

        @plan ||= record.fetch('comparison')
        raise ArgumentError, 'The state directory mixes comparisons' unless record.fetch('comparison') == @plan

        @records[id] = record
      end

      def resume(current, budget)
        read(recover: true)
        unless @digests && @budget == budget && @plan.except('invocation') == current.except('invocation')
          raise ArgumentError, 'Resume requires the original comparison and budget'
        end

        check_budget(budget.fetch('budget'))
        return if @digests == @actual

        @digests = @actual
        persist
      end

      def check_budget(directory)
        BudgetLedger.new(directory).transaction do |calls|
          raise Budget::Stopped, 'unaccounted_trial' if calls.values.any? { |call| call['dollars'].nil? }

          @actual.each do |id, digest|
            call = calls.fetch(id)
            unless call.values_at('kind', 'scope', 'digest') == ['pr', @budget['scope'], digest]
              raise Budget::Stopped, 'Missing or mismatched replay settlement'
            end
          end
          [nil, nil]
        end
      end
    end
  end
end
