# frozen_string_literal: true

module Trifle
  module Stats
    class Nocturnal # rubocop:disable Metrics/ClassLength
      UNIT_MAP = {
        's' => :second,
        'm' => :minute,
        'h' => :hour,
        'd' => :day,
        'w' => :week,
        'mo' => :month,
        'q' => :quarter,
        'y' => :year
      }.freeze

      DAYS_INTO_WEEK = {
        sunday: 0, monday: 1, tuesday: 2, wednesday: 3,
        thursday: 4, friday: 5, saturday: 6
      }.freeze

      def self.timeline(from:, to:, offset:, unit:, config: nil)
        list = []
        from = new(from, config: config).floor(offset, unit)
        to = new(to, config: config).floor(offset, unit)
        item = from.dup
        while item <= to
          list << item
          candidate = new(item, config: config).add(offset, unit)
          item = new(candidate, config: config).floor(offset, unit)
        end
        list
      end

      attr_reader :time

      def initialize(time, config: nil)
        @time = time
        @config = config
      end

      def config
        @config || Trifle::Stats.default
      end

      def add(offset, unit) # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength
        raise ArgumentError, "Expected Time object, got #{time.class}" unless time.is_a?(Time)
        raise ArgumentError, 'Offset must be numeric' unless offset.is_a?(Numeric)
        raise ArgumentError, "Invalid unit: #{unit}" unless Trifle::Stats::Nocturnal::UNIT_MAP.values.include?(unit)

        case unit
        when :second
          add_elapsed(offset)
        when :minute
          add_elapsed(offset * 60)
        when :hour
          add_elapsed(offset * 3600)
        when :day
          add_days(calendar_offset(offset))
        when :week
          add_days(calendar_offset(offset) * 7)
        when :month
          add_months(calendar_offset(offset))
        when :quarter
          add_months(calendar_offset(offset) * 3)
        when :year
          add_years(calendar_offset(offset))
        end
      end

      def floor(offset, unit) # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength
        raise ArgumentError, "Expected Time object, got #{time.class}" unless time.is_a?(Time)
        raise ArgumentError, 'Segment size must be positive' unless offset.positive?
        raise ArgumentError, "Invalid unit: #{unit}" unless Trifle::Stats::Nocturnal::UNIT_MAP.values.include?(unit)

        source = localized_time

        case unit
        when :second
          # Floor to second segment boundary
          total_seconds = source.sec
          floored_seconds = (total_seconds / offset) * offset
          subtract_elapsed(source, (total_seconds - floored_seconds) + source.subsec)

        when :minute
          # Floor to minute segment boundary (segments start from beginning of hour)
          minutes_from_hour_start = source.min
          floored_minutes = (minutes_from_hour_start / offset) * offset
          seconds = ((minutes_from_hour_start - floored_minutes) * 60) + source.sec + source.subsec
          subtract_elapsed(source, seconds)

        when :hour
          # Hour segments are elapsed durations anchored at local day start.
          day_start = local_midnight(source.to_date, source)
          segment = offset * 3600
          elapsed = source - day_start
          add_elapsed_to(day_start, (elapsed / segment).floor * segment)

        when :day
          # Floor to day segment boundary (segments start from beginning of year)
          days_from_year_start = source.yday - 1 # yday is 1-indexed, we want 0-indexed
          floored_days = (days_from_year_start / offset) * offset
          result_date = Date.new(source.year, 1, 1) + floored_days
          local_midnight(result_date, source)

        when :week
          # Floor to week segment boundary (segments start from beginning of year)
          year_start_date = Date.new(source.year, 1, 1)

          # Find the first week boundary of the year based on week_start
          week_start_offset = DAYS_INTO_WEEK.fetch(config.beginning_of_week)
          year_start_wday = year_start_date.wday
          days_to_first_week_start = (week_start_offset - year_start_wday) % 7
          first_week_start = year_start_date + days_to_first_week_start

          # If current time is before first week boundary, use year start
          if source.to_date < first_week_start
            local_midnight(year_start_date, source)
          else
            weeks_since_first = ((source.to_date - first_week_start).to_i / 7)
            floored_weeks = (weeks_since_first / offset) * offset

            result_date = first_week_start + (floored_weeks * 7)
            local_midnight(result_date, source)
          end

        when :month
          # Floor to month segment boundary (from start of year)
          months_from_jan = source.month - 1 # 0-indexed
          floored_months = (months_from_jan / offset) * offset
          date = Date.new(source.year, floored_months + 1, 1)
          local_midnight(date, source)

        when :quarter
          # Floor to quarter segment boundary
          current_quarter = ((source.month - 1) / 3) # 0-indexed quarters
          floored_quarters = (current_quarter / offset) * offset
          quarter_start_month = (floored_quarters * 3) + 1
          date = Date.new(source.year, quarter_start_month, 1)
          local_midnight(date, source)

        when :year
          # Floor to year segment boundary
          floored_years = (source.year / offset) * offset
          date = Date.new(floored_years, 1, 1)
          local_midnight(date, source)
        end
      end

      private

      def add_elapsed(seconds)
        add_elapsed_to(time, seconds)
      end

      def add_elapsed_to(source, seconds)
        config.tz.utc_to_local((source + seconds).getutc)
      end

      def subtract_elapsed(source, seconds)
        config.tz.utc_to_local((source - seconds).getutc)
      end

      def add_days(days)
        source = localized_time
        local_time_for_source(source.to_date + days, source)
      end

      def add_months(months)
        source = localized_time
        total_months = (source.year * 12) + (source.month - 1) + months
        year, month_index = total_months.divmod(12)
        month = month_index + 1
        day = [source.day, days_in_month(year, month)].min

        local_time_for_source(Date.new(year, month, day), source)
      end

      def add_years(years)
        source = localized_time
        year = source.year + years
        day = [source.day, days_in_month(year, source.month)].min

        local_time_for_source(Date.new(year, source.month, day), source)
      end

      def localized_time
        config.tz.utc_to_local(time.getutc)
      end

      def calendar_offset(offset)
        return offset if offset.is_a?(Integer)

        raise ArgumentError, 'Offset must be an integer for calendar units'
      end

      def local_midnight(date, source)
        local_time(date, source: source, hour: 0, minute: 0, second: 0)
      end

      def local_time_for_source(date, source)
        local_time(
          date,
          source: source,
          hour: source.hour,
          minute: source.min,
          second: source.sec,
          sub_second: source.subsec
        )
      end

      def local_time(date, source:, **clock)
        clock = { hour: 0, minute: 0, second: 0, sub_second: 0 }.merge(clock)
        config.tz.local_time(
          date.year, date.month, date.day,
          clock[:hour], clock[:minute], clock[:second], clock[:sub_second], source.dst?
        )
      rescue TZInfo::AmbiguousTime
        resolve_ambiguous_time(date, clock, source)
      rescue TZInfo::PeriodNotFound
        resolve_missing_time(date, clock, source)
      end

      def resolve_ambiguous_time(date, clock, source)
        timestamp = local_timestamp(date, clock)
        periods = config.tz.periods_for_local(timestamp)
        period = periods.find { |candidate| candidate.observed_utc_offset == source.utc_offset } || periods.first
        config.tz.utc_to_local(Time.at(timestamp.to_r - period.observed_utc_offset).utc)
      end

      def resolve_missing_time(date, clock, source)
        timestamp = local_timestamp(date, clock)
        transition = missing_time_transition(timestamp)
        raise TZInfo::PeriodNotFound, timestamp.to_s unless transition

        gap = transition.offset.observed_utc_offset - transition.previous_offset.observed_utc_offset
        shifted = timestamp + gap
        shifted_clock = { hour: shifted.hour, minute: shifted.min, second: shifted.sec, sub_second: shifted.subsec }
        local_time(shifted.to_date, source: source, **shifted_clock)
      end

      def missing_time_transition(timestamp)
        config.tz.transitions_up_to(timestamp + 172_800, timestamp - 172_800).find do |transition|
          missing_time_transition?(timestamp, transition)
        end
      end

      def missing_time_transition?(timestamp, transition)
        previous_offset = transition.previous_offset.observed_utc_offset
        next_offset = transition.offset.observed_utc_offset
        return false unless next_offset > previous_offset

        start_at = transition.at.to_time + previous_offset
        end_at = transition.at.to_time + next_offset
        timestamp >= start_at && timestamp < end_at
      end

      def local_timestamp(date, clock)
        Time.utc(
          date.year, date.month, date.day,
          clock[:hour], clock[:minute], clock[:second] + clock[:sub_second]
        )
      end

      def days_in_month(year, month)
        Date.new(year, month, -1).day
      end
    end
  end
end
