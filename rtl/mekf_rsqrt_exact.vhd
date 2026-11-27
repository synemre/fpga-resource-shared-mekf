library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- Experimental selectable u32/24 -> u32/(28 or24) mathematical floor rSqrt.
-- Finite tests against the original Newton block do not prove all-input equality.
entity mekf_rsqrt_exact is
  port (
    clk, reset : in std_logic;
    request_valid : in std_logic;
    format_f24 : in std_logic;
    request_ready : out std_logic;
    norm_word : in std_logic_vector(31 downto 0);
    result_valid : out std_logic;
    result_ready : in std_logic;
    result_data : out std_logic_vector(31 downto 0)
  );
end entity;

architecture rtl of mekf_rsqrt_exact is
  type state_t is (idle, saturated_result, divide, square_root, output_hold);
  signal state : state_t := idle;
  signal selected_f24 : std_logic := '0';
  signal denominator : unsigned(31 downto 0) := (others => '0');
  signal div_remainder : unsigned(32 downto 0) := (others => '0');
  signal quotient, radicand : unsigned(63 downto 0) := (others => '0');
  signal root_remainder : unsigned(33 downto 0) := (others => '0');
  signal root : unsigned(31 downto 0) := (others => '0');
  signal divide_bit : natural range 0 to 80 := 80;
  signal root_bit : natural range 0 to 31 := 31;
  signal result_reg : std_logic_vector(31 downto 0) := (others => '0');
begin
  request_ready <= '1' when state = idle else '0';
  result_valid <= '1' when state = output_hold else '0';
  result_data <= result_reg;
  process(clk)
    variable remainder_next : unsigned(32 downto 0);
    variable quotient_next : unsigned(63 downto 0);
    variable root_rem_next, trial : unsigned(33 downto 0);
    variable root_next : unsigned(31 downto 0);
  begin
    if rising_edge(clk) then
      if reset = '1' then
        state <= idle; denominator <= (others => '0');
        div_remainder <= (others => '0'); quotient <= (others => '0');
        radicand <= (others => '0'); root_remainder <= (others => '0');
        root <= (others => '0'); divide_bit <= 80; root_bit <= 31;
        result_reg <= (others => '0');
      else
        case state is
          when idle =>
            if request_valid = '1' then
              selected_f24 <= format_f24;
              if (format_f24 = '0' and unsigned(norm_word) <= to_unsigned(65536,32)) or
                 (format_f24 = '1' and unsigned(norm_word) <= to_unsigned(256,32)) then
                state <= saturated_result;
              else
                denominator <= unsigned(norm_word);
                div_remainder <= (others => '0'); quotient <= (others => '0');
                if format_f24 = '1' then divide_bit <= 72; else divide_bit <= 80; end if; state <= divide;
              end if;
            end if;
          when saturated_result =>
            result_reg <= (others => '1'); state <= output_hold;
          when divide =>
            remainder_next := shift_left(div_remainder, 1);
            -- Numerator is the constant 2^80, processed from bit 80 to bit 0.
            if (selected_f24 = '0' and divide_bit = 80) or (selected_f24 = '1' and divide_bit = 72) then remainder_next(0) := '1'; end if;
            quotient_next := shift_left(quotient, 1);
            if remainder_next >= resize(denominator, 33) then
              remainder_next := remainder_next - resize(denominator, 33);
              quotient_next(0) := '1';
            end if;
            div_remainder <= remainder_next; quotient <= quotient_next;
            if divide_bit = 0 then
              radicand <= quotient_next; root <= (others => '0');
              root_remainder <= (others => '0'); root_bit <= 31;
              state <= square_root;
            else divide_bit <= divide_bit - 1; end if;
          when square_root =>
            root_rem_next := shift_left(root_remainder, 2);
            root_rem_next(1 downto 0) := radicand(63 downto 62);
            trial := shift_left(resize(root, 34), 2); trial(0) := '1';
            root_next := shift_left(root, 1);
            if root_rem_next >= trial then
              root_rem_next := root_rem_next - trial; root_next(0) := '1';
            end if;
            root_remainder <= root_rem_next; root <= root_next;
            radicand <= shift_left(radicand, 2);
            if root_bit = 0 then
              result_reg <= std_logic_vector(root_next); state <= output_hold;
            else root_bit <= root_bit - 1; end if;
          when output_hold =>
            if result_ready = '1' then state <= idle; end if;
        end case;
      end if;
    end if;
  end process;
end architecture;
