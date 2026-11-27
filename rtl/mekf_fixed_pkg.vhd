library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package mekf_fixed_pkg is
  subtype word_t is std_logic_vector(31 downto 0);
  subtype wide_t is signed(95 downto 0);
  function extend_word(value : word_t; is_signed : std_logic) return wide_t;
  -- Callers supply at most a 65-bit integer; fractions are 0..63 -> 0..31.
  -- This leaves room for every supported left shift without discarding bits.
  function quantize(value : wide_t; source_fraction, result_fraction : natural;
                    result_signed, round_floor : std_logic) return word_t;
end package;

package body mekf_fixed_pkg is
  function extend_word(value : word_t; is_signed : std_logic) return wide_t is
  begin
    if is_signed = '1' then return resize(signed(value), 96);
    else return signed(resize(unsigned(value), 96)); end if;
  end;

  function quantize(value : wide_t; source_fraction, result_fraction : natural;
                    result_signed, round_floor : std_logic) return word_t is
    variable scaled, upper_bound, lower_bound : wide_t;
    variable discarded : boolean;
    variable count : natural;
  begin
    assert source_fraction <= 63 and result_fraction <= 31
      report "Unsupported fixed-point fraction length" severity failure;
    scaled := value;
    if source_fraction > result_fraction then
      count := source_fraction - result_fraction;
      scaled := shift_right(value, count);
      discarded := false;
      for bit_index in 0 to 62 loop
        if bit_index < count and value(bit_index) = '1' then discarded := true; end if;
      end loop;
      if round_floor = '0' and value(95) = '1' and discarded then
        scaled := scaled + 1;
      end if;
    elsif result_fraction > source_fraction then
      scaled := shift_left(value, result_fraction - source_fraction);
    end if;
    if result_signed = '1' then
      upper_bound := shift_left(to_signed(1, 96), 31) - 1;
      lower_bound := -shift_left(to_signed(1, 96), 31);
    else
      upper_bound := shift_left(to_signed(1, 96), 32) - 1;
      lower_bound := (others => '0');
    end if;
    if scaled > upper_bound then return std_logic_vector(upper_bound(31 downto 0));
    elsif scaled < lower_bound then return std_logic_vector(lower_bound(31 downto 0));
    else return std_logic_vector(scaled(31 downto 0)); end if;
  end;
end package body;
