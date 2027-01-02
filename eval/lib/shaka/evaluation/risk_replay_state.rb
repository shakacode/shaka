# frozen_string_literal: true

require 'tempfile'

module Shaka
  module Evaluation
    # A failed retry adds cost, but only a completed rating can fill a planned repeat.
    module RiskReplayRecords
      module_function

      def completed(records)
        slots = records.filter_map { |record| record.values_at('case', 'arm', 'repeat') if rating(record) }
        pending = records.filter_map { |record| record.values_at('case', 'arm', 'repeat') if record['unresolved'] }
        claimed = slots + pending
        raise ArgumentError, 'Duplicate completed repeat' unless claimed.uniq.size == claimed.size

        slots
      end

      def rating(record)
        result = record.fetch('result')
        return if record['unresolved'] || record['success'] == false
        return unless result['status'] == 'completed'

        result.dig('risk', 'rating') if RiskReplay.rated?(result)
      end

      # A model comparison may deliberately use two models. A rubric or settings comparison may not.
      def routed_models(records, plan)
        records.each_with_object({}) do |record, routes|
          next unless rating(record)

          add_route(routes, plan.dig('arms', record.fetch('arm'), 'model'), record['usage'])
        end
      end

      def add_route(routes, model, usage)
        observed = Array(usage&.dig('models')).map { |entry| entry['routed_model'] || 'UNKNOWN' }
        routes[model] = Array(routes[model]) | (observed.any? ? observed : ['UNKNOWN'])
        return if (routes[model] - ['UNKNOWN']).size <= 1

        raise ArgumentError, 'Incompatible routed models'
      end

      def pinned!(plan)
        tools = plan.fetch('tools')
        raise ArgumentError, 'Missing helper or pricing snapshot' unless tools['rubrics'] && plan['rate_card']
        return if ReviewReplayFixture::SHA.match?(tools.fetch('helper')) && tools.fetch('cli') != 'UNKNOWN'

        raise ArgumentError, 'Risk replays need a clean helper revision and known CLI version'
      end

      # A reservation without a verified result has unknown cost and cannot supply a rating.
      def unresolved(slot, plan)
        id, arm, repeat = slot
        { 'case' => id, 'arm' => arm, 'repeat' => repeat, 'selection' => plan.fetch('arms').fetch(arm),
          'result' => {}, 'unresolved' => true }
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

    # Write in the locked state directory. Only a complete, synced file can replace the previous inventory.
    module RiskReplayFiles
      def synchronize(mode)
        File.open(@directory) do |lock|
          raise IOError, 'Replay state is busy' unless lock.flock(mode | File::LOCK_NB)

          yield
        end
      end

      def read(recover: false)
        @plan, @budget, @slots, @digests, @next_id = JSON.parse(File.binread(@journal)) if File.exist?(@journal)
        @actual = {}
        files.each { |name| load_record(name) }
        check_inventory(recover) if @digests

        self
      end

      def write_record(id, bytes)
        # The old scorer reads every *.json and cannot tell an unresolved call from a valid rating.
        path = File.join(@directory, "#{id}.replay")
        raise IOError, 'Duplicate replay record' if File.exist?(path)

        replace_file(path, bytes)
      end

      private

      def files = Dir.glob('*.{json,replay}', base: @directory)

      def load_record(name)
        id = File.basename(name, '.*')
        raise IOError, 'Duplicate replay record' if @actual.key?(id)

        bytes = File.binread(File.join(@directory, name))
        @actual[id] = "sha256:#{Digest::SHA256.hexdigest(bytes)}"
        store_record(id, JSON.parse(bytes))
      end

      def persist
        replace_file(@journal, "#{JSON.generate([@plan, @budget, @slots, @digests, @next_id])}\n")
      end

      def replace_file(path, bytes)
        Tempfile.create('replay', @directory) do |file|
          file.write(bytes)
          file.fsync
          File.rename(file.path, path)
          File.open(@directory, &:fsync)
        end
      end
    end

    # One directory per batch. Keep an inventory independent of the records so losing a paid
    # result cannot turn its slot back into an unattempted call.
    class RiskReplayState
      include RiskReplayFiles

      attr_reader :plan, :records

      def budget_id(budget = @budget)
        directory, scope, cap = Hash(budget).fetch_values('budget', 'scope', 'cap')
        [directory, scope, BudgetLimits.amount(cap)]
      end

      def initialize(directory)
        @directory = directory
        @journal = File.join(directory, 'comparison.jsonl')
        @records = {}
      end

      def start(comparison, options, rows)
        budget = options.slice(:scope, :budget, :cap).transform_keys(&:to_s)
        current = JSON.parse(JSON.generate(comparison))
        RiskReplayRecords.pinned!(current)
        if options[:resume]
          resume(current, budget)
          comparison[:invocation] = @plan.fetch('invocation')
          return progress(rows)
        end
        create(current, budget)
        [Set.new, {}]
      end

      # An interruption cannot erase the link from this batch to an already launched call.
      def reserve(budget, case_id, arm, repeat)
        id = budget.reserve(id: @next_id) do |call|
          @slots[call] = [case_id, arm, repeat]
          persist
        end
        # Rotate only after the ledger start, always before launch. An unstarted intent keeps its ID.
        @next_id = SecureRandom.uuid
        persist
        id
      end

      def save(id, digest)
        @digests[id] = digest
        persist
        digest
      end

      def checked_records(rows)
        raise ArgumentError, 'Invalid arms' unless @plan.fetch('arms').keys.sort == %w[baseline candidate]
        raise ArgumentError, 'Invalid repeats' unless (1..5).to_a.include?(@plan.fetch('repeats'))

        @records.each_value { |record| RiskReplayRecords.check_record(record, rows, @plan) }
        @records.values
      end

      private

      def progress(rows)
        saved = checked_records(rows.to_h { |row| [row.fetch('id'), row] })
        [RiskReplayRecords.completed(saved).to_set, RiskReplayRecords.routed_models(saved, @plan)]
      end

      # The first reservation persists the plan and slot together, before the ledger start.
      def create(current, budget)
        raise ArgumentError, 'Use a new state directory or --resume' if File.exist?(@journal) || files.any?

        @plan = current
        @budget = budget
        @next_id = SecureRandom.uuid
        @slots = {}
        @digests = {}
      end

      def check_inventory(recover)
        slots = @records.transform_values { |record| record.values_at('case', 'arm', 'repeat') }
        raise IOError, 'Missing or changed replay records' unless slots <= @slots && @digests <= @actual
        return mark_unresolved unless recover

        raise IOError, 'Missing reserved result' unless slots == @slots.except(@next_id)
      end

      def mark_unresolved
        @slots.except(*@digests.keys).each { |id, slot| @records[id] = RiskReplayRecords.unresolved(slot, @plan) }
      end

      def store_record(id, record)
        raise IOError, 'Missing replay inventory' if !@digests && record.key?('success')

        @plan ||= record.fetch('comparison')
        raise ArgumentError, 'The state directory mixes comparisons' unless record.fetch('comparison') == @plan

        record['unresolved'] = true if record.dig('result', 'cli_changed')
        @records[id] = record
      end

      def resume(current, budget)
        read(recover: true)
        raise ArgumentError, 'CLI version changed during review' if @records.values.any? { |r| r['unresolved'] }

        unless @digests && budget_id == budget_id(budget) && @plan.except('invocation') == current.except('invocation')
          raise ArgumentError, 'Resume requires the original comparison and budget'
        end

        check_budget(budget.fetch('budget'))
        return if @digests == @actual

        @digests = @actual
        persist
      end

      def check_settlement(call, id, digest)
        amount = @records.fetch(id).dig('usage', 'cache_neutral_dollars')
        raise Budget::Stopped, 'Unknown replay cost' unless amount.is_a?(Numeric)

        expected = ['pr', @budget['scope'], digest, BudgetLimits.amount(amount)]
        return if call.values_at('kind', 'scope', 'digest', 'dollars') == expected

        raise Budget::Stopped, 'Missing or mismatched replay settlement'
      end

      def check_budget(directory)
        BudgetLedger.new(directory).transaction do |calls|
          raise IOError, 'Missing reserved result' if @slots.key?(@next_id) && calls.key?(@next_id)
          raise Budget::Stopped, 'unaccounted_trial' if calls.values.any? { |call| call['dollars'].nil? }

          @actual.each { |id, digest| check_settlement(calls.fetch(id), id, digest) }
          [nil, nil]
        end
      end
    end
  end
end
