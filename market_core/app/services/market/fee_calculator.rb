module Market
  # Tarkov-inspired progressive Flea Market listing fee calculator.
  #
  # Formula:
  #   V0 = base_price * quantity        (intrinsic offer value)
  #   VR = price_per_unit * quantity    (requested offer value)
  #   fee = (V0 * TI * 4^P0) + (VR * TR * 4^PR)
  #
  # Near base_price, fee is ~5%. Listing far above or below base_price ramps up
  # exponentially via log10(ratio) to discourage market manipulation / spam.
  class FeeCalculator
    include Market::Errors

    TI = 0.025
    TR = 0.025
    MAX_EXPONENT = 4.0
    MAX_REP_DISCOUNT = 0.15

    def self.calculate(base_price:, price_per_unit:, quantity:, trader_reputation: 0.0)
      raise ValidationError, "base_price must be positive" unless base_price.to_i.positive?
      raise ValidationError, "price_per_unit must be positive" unless price_per_unit.to_i.positive?
      raise ValidationError, "quantity must be positive" unless quantity.to_i.positive?

      v0 = base_price.to_f * quantity.to_i
      vr = price_per_unit.to_f * quantity.to_i

      p0 = Math.log10(v0 / vr)
      pr = Math.log10(vr / v0)

      p0 = p0**1.08 if vr < v0
      pr = pr**1.08 if vr >= v0

      p0 = p0.clamp(-MAX_EXPONENT, MAX_EXPONENT)
      pr = pr.clamp(-MAX_EXPONENT, MAX_EXPONENT)

      raw_fee = (v0 * TI * (4.0**p0)) + (vr * TR * (4.0**pr))

      # Higher trader reputation grants up to a 15% fee discount
      rep_discount = [ [ trader_reputation.to_f * 0.01, 0.0 ].max, MAX_REP_DISCOUNT ].min
      discounted_fee = raw_fee * (1.0 - rep_discount)

      [ discounted_fee.round, 1 ].max
    end
  end
end
