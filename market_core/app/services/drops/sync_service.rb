module Drops
  # Synchronizes a user's free item drop stack against system time.
  # Grants 2 drops per day (1 every 12 hours), stacking up to 7 days (14 drops max).
  class SyncService
    DROPS_PER_DAY  = 2
    MAX_STACK_DAYS = 7
    MAX_DROPS      = DROPS_PER_DAY * MAX_STACK_DAYS
    DROP_INTERVAL  = 12.hours

    def self.call(user, now: Time.current, lock: true)
      if lock
        user.with_lock { sync!(user, now) }
      else
        sync!(user, now)
      end

      status_for(user, now: now)
    end

    def self.status_for(user, now: Time.current)
      at_cap = user.drops_available >= MAX_DROPS
      next_at = at_cap || user.last_drop_granted_at.nil? ? nil : (user.last_drop_granted_at + DROP_INTERVAL)
      seconds_left = next_at ? [(next_at - now).ceil, 0].max : 0

      {
        drops_available: user.drops_available,
        max_drops: MAX_DROPS,
        drops_per_day: DROPS_PER_DAY,
        max_stack_days: MAX_STACK_DAYS,
        next_drop_at: next_at&.iso8601,
        seconds_until_next_drop: seconds_left,
        server_time: now.iso8601
      }
    end

    def self.sync!(user, now)
      if user.last_drop_granted_at.nil?
        user.drops_available = user.drops_available.clamp(0, MAX_DROPS)
        user.last_drop_granted_at = now
        user.save!
        return
      end

      elapsed = now - user.last_drop_granted_at
      if elapsed.negative?
        # System clock moved backward; reset anchor to current system time.
        user.last_drop_granted_at = now
        user.save!
        return
      end

      if user.drops_available >= MAX_DROPS
        user.last_drop_granted_at = now
        user.save! if user.changed?
        return
      end

      return if elapsed < DROP_INTERVAL

      earned = (elapsed / DROP_INTERVAL).floor
      new_available = [user.drops_available + earned, MAX_DROPS].min

      user.drops_available = new_available
      user.last_drop_granted_at = if new_available >= MAX_DROPS
                                    now
                                  else
                                    user.last_drop_granted_at + (earned * DROP_INTERVAL)
                                  end
      user.save!
    end
    private_class_method :sync!
  end
end
