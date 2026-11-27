library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.mekf_fixed_pkg.all;
use work.mekf_program_pkg.all;

entity mekf_full_core is
  port (
    clk, reset : in std_logic;
    input_valid : in std_logic; input_ready : out std_logic;
    input_address : in unsigned(6 downto 0); input_data : in word_t;
    start_valid : in std_logic; start_ready : out std_logic;
    start_feedback : in std_logic; fault_flags : out std_logic_vector(1 downto 0);
    busy, done : out std_logic; done_ready : in std_logic;
    read_valid : in std_logic; read_ready : out std_logic;
    read_address : in unsigned(10 downto 0); read_debug : in std_logic;
    read_data_valid : out std_logic; read_data : out word_t
  );
end entity;

architecture rtl of mekf_full_core is
  type state_t is (loading, fetch_instruction, decode_instruction,
                  read_a, capture_a, read_b, capture_b, read_c, capture_c,
                  issue, wait_arithmetic, wait_normalizer, reciprocal_find,
                  reciprocal_scale, reciprocal_sign, feedback_read, feedback_write, completed);
  signal state : state_t := loading;
  type memory_t is array(0 to 2047) of word_t;
  signal memory : memory_t;
  signal program_rom : program_t := PROGRAM;
  attribute ram_style : string;
  attribute rom_style : string;
  attribute ram_style of memory : signal is "block";
  attribute rom_style of program_rom : signal is "block";
  signal memory_address : natural range 0 to 2047 := 0;
  signal memory_data : word_t;
  signal pc : natural range 0 to PROGRAM_LENGTH-1 := 0;
  signal instruction : instruction_t;
  signal written : std_logic_vector(98 downto 0) := (others => '0');
  constant ALL_WRITTEN : std_logic_vector(98 downto 0) := (others => '1');
  signal av, bv, cv, ar_data, nr_data : word_t := (others => '0');
  signal ar_request, ar_ready, ar_valid, ar_ack : std_logic;
  signal nr_request, nr_ready, nr_valid, nr_ack : std_logic;
  signal nr_format_f24 : std_logic;
  signal read_pending, read_response : std_logic := '0';
  signal response_data : word_t := (others => '0');
  signal destination : natural range 0 to 2047;
  signal memory_write_address : natural range 0 to 2047 := 0;
  signal memory_write_data : word_t := (others=>'0');
  signal memory_write_enable : std_logic := '0';
  signal state_valid : std_logic := '0';
  signal feedback_index : natural range 0 to 42 := 0;
  signal reciprocal_magnitude, reciprocal_shifted : unsigned(31 downto 0) := (others=>'0');
  signal reciprocal_exponent : natural range 0 to 32 := 0;
  signal reciprocal_negative, reciprocal_zero : std_logic := '0';
  signal faults : std_logic_vector(1 downto 0) := "00";
  function nonstate_complete(mask:std_logic_vector(98 downto 0)) return boolean is
    constant TOP_ONES : std_logic_vector(52 downto 0) := (others=>'1');
  begin return mask(98 downto 46)=TOP_ONES and mask(2 downto 0)="111";end;
  function state_address(index:natural) return natural is
  begin
    if index<4 then return index+6;
    elsif index<7 then return index-1;
    else return index+3;end if;
  end;
begin
  destination <= 0 when reset='1' else to_integer(unsigned(instruction(75 downto 65)));
  input_ready <= '1' when state=loading and start_valid='0' and input_address<99 else '0';
  start_ready <= '1' when state=loading and input_valid='0' and
    ((start_feedback='0' and written=ALL_WRITTEN) or
     (start_feedback='1' and state_valid='1' and nonstate_complete(written))) else '0';
  fault_flags <= faults;
  busy <= '0' when state=loading or state=completed else '1';
  done <= '1' when state=completed else '0';
  read_ready <= '1' when state=completed and done_ready='0' and
    ((read_debug='1' and read_address<MEMORY_WORDS) or (read_debug='0' and read_address<43)) else '0';
  read_data_valid <= read_response;
  read_data <= response_data;
  ar_request <= '1' when state=issue and instruction(99 downto 98)="00" else '0';
  nr_request <= '1' when state=issue and instruction(99 downto 98)="01" else '0';
  ar_ack <= '1' when state=wait_arithmetic else '0';
  nr_ack <= '1' when state=wait_normalizer else '0';
  arithmetic_unit : entity work.mekf_arithmetic
    port map(clk,reset,ar_request,ar_ready,instruction(97 downto 96),av,bv,cv,
      instruction(91),instruction(92),instruction(93),
      unsigned(instruction(80 downto 76)),unsigned(instruction(85 downto 81)),
      unsigned(instruction(90 downto 86)),instruction(94),instruction(95),
      ar_valid,ar_ack,ar_data);
  nr_format_f24 <= '1' when unsigned(instruction(90 downto 86))=24 else '0';
  normalizer_unit : entity work.mekf_rsqrt_exact
    port map(clk,reset,nr_request,nr_format_f24,nr_ready,av,nr_valid,nr_ack,nr_data);

  process(all)
  begin
    memory_address <= 0;
    case state is
      when read_a => memory_address <= to_integer(unsigned(instruction(42 downto 32)));
      when read_b => memory_address <= to_integer(unsigned(instruction(53 downto 43)));
      when read_c => memory_address <= to_integer(unsigned(instruction(64 downto 54)));
      when feedback_read => memory_address <= OUTPUT_MAP(feedback_index);
      when completed =>
        if read_valid='1' and read_ready='1' then
          if read_debug='1' then memory_address <= to_integer(read_address);
          elsif read_address<43 then memory_address <= OUTPUT_MAP(to_integer(read_address)); end if;
        end if;
      when others => null;
    end case;
  end process;
  -- One explicit write port; the original state-selected writes occur on
  -- the same edges. Keep the RAM/ROM output registers uninitialized: valid
  -- handshakes prevent observation before a known transaction/read completes.
  process(all)
  begin
    memory_write_address<=destination;memory_write_data<=(others=>'0');memory_write_enable<='0';
    if reset='0' then
      case state is
        when loading =>
          if input_valid='1' and input_ready='1' then
            memory_write_address<=to_integer(input_address);memory_write_data<=input_data;memory_write_enable<='1';
          end if;
        when decode_instruction =>
          if instruction(99 downto 98)="11" and instruction(97 downto 96)="00" then
            memory_write_data<=instruction(31 downto 0);memory_write_enable<='1';
          end if;
        when issue =>
          if instruction(99 downto 98)="11" then
            if cv/=x"00000000" then memory_write_data<=av;else memory_write_data<=bv;end if;
            memory_write_enable<='1';
          end if;
        when wait_arithmetic =>
          if ar_valid='1' then memory_write_data<=ar_data;memory_write_enable<='1';end if;
        when wait_normalizer =>
          if nr_valid='1' then memory_write_data<=nr_data;memory_write_enable<='1';end if;
        when reciprocal_scale =>
          if reciprocal_exponent<=30 then
            memory_write_data<=std_logic_vector(shift_left(reciprocal_magnitude,30-reciprocal_exponent));
          else memory_write_data<=std_logic_vector(shift_right(reciprocal_magnitude,reciprocal_exponent-30));end if;
          memory_write_enable<='1';
        when reciprocal_sign =>
          if reciprocal_zero='1' then memory_write_data<=x"7FFFFFFF";
          elsif reciprocal_negative='1' then memory_write_data<=std_logic_vector(-signed(reciprocal_shifted));
          else memory_write_data<=std_logic_vector(reciprocal_shifted);end if;
          memory_write_enable<='1';
        when feedback_write =>
          memory_write_address<=state_address(feedback_index);memory_write_data<=memory_data;memory_write_enable<='1';
        when others => null;
      end case;
    end if;
  end process;
  -- A single synchronous read port and single write port. No RAM reset.
  process(clk)
  begin
    if rising_edge(clk) then
      if memory_write_enable='1' then memory(memory_write_address)<=memory_write_data;end if;
      memory_data <= memory(memory_address);
      instruction <= program_rom(pc);
    end if;
  end process;
  process(clk)
    procedure advance is
    begin
      if pc=PROGRAM_LENGTH-1 then state<=completed;state_valid<='1';
      else pc<=pc+1; state<=fetch_instruction; end if;
    end procedure;
  begin
    if rising_edge(clk) then
      if reset='1' then
        state<=loading; pc<=0; written<=(others=>'0');state_valid<='0';
        feedback_index<=0;reciprocal_exponent<=0;reciprocal_negative<='0';reciprocal_zero<='0';
        reciprocal_magnitude<=(others=>'0');reciprocal_shifted<=(others=>'0');faults<="00";
        av<=(others=>'0');bv<=(others=>'0');cv<=(others=>'0');
        read_pending<='0';read_response<='0';response_data<=(others=>'0');
      else
        read_response<=read_pending;
        if read_pending='1' then response_data<=memory_data; end if;
        read_pending<=read_valid and read_ready;
        case state is
          when loading =>
            if input_valid='1' and input_ready='1' then
              written(to_integer(input_address))<='1';
            end if;
            if start_valid='1' and start_ready='1' then
              pc<=0;faults<="00";
              if start_feedback='1' then feedback_index<=0;state<=feedback_read;
              else state<=fetch_instruction;end if;
            end if;
          when fetch_instruction => state<=decode_instruction;
          when decode_instruction =>
            if instruction(99 downto 98)="11" and instruction(97 downto 96)="00" then
              advance;
            else state<=read_a;end if;
          when read_a => state<=capture_a;
          when capture_a => av<=memory_data;state<=read_b;
          when read_b => state<=capture_b;
          when capture_b => bv<=memory_data;state<=read_c;
          when read_c => state<=capture_c;
          when capture_c => cv<=memory_data;state<=issue;
          when issue =>
            if ar_request='1' and ar_ready='1' then state<=wait_arithmetic;
            elsif nr_request='1' and nr_ready='1' then
              if av=x"00000000" then faults(0)<='1';end if;
              state<=wait_normalizer;
            elsif instruction(99 downto 98)="10" then
              if instruction(97 downto 96)="00" then
                reciprocal_negative<=av(31);
                if av=x"00000000" then reciprocal_zero<='1';else reciprocal_zero<='0';end if;
                if av(31)='1' then reciprocal_magnitude<=unsigned(not av)+1;
                else reciprocal_magnitude<=unsigned(av);end if;
                if av(31)='1' or av=x"00000000" then faults(1)<='1';end if;
                state<=reciprocal_find;
              else
                reciprocal_shifted<=shift_right(unsigned(av),reciprocal_exponent);
                state<=reciprocal_sign;
              end if;
            elsif instruction(99 downto 98)="11" then
              advance;
            end if;
          when wait_arithmetic =>
            if ar_valid='1' then advance;end if;
          when wait_normalizer =>
            if nr_valid='1' then advance;end if;
          when reciprocal_find =>
            reciprocal_exponent<=0;
            for index in 0 to 31 loop
              if reciprocal_magnitude(index)='1' then reciprocal_exponent<=index+1;end if;
            end loop;
            state<=reciprocal_scale;
          when reciprocal_scale => advance;
          when reciprocal_sign => advance;
          when feedback_read => state<=feedback_write;
          when feedback_write =>
            if feedback_index=42 then state<=fetch_instruction;
            else feedback_index<=feedback_index+1;state<=feedback_read;end if;
          when completed =>
            if done_ready='1' then written<=(others=>'0');state<=loading;end if;
        end case;
      end if;
    end if;
  end process;
end architecture;
