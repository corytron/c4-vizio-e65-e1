# The driver.xml surface (#2)

Status: contract, 2026-12-05, issue #2, written by agent W4 of the second
build wave for the coordinator, who pastes the fragments below into
`src/vizio_smartcast/driver.xml`. It is the XML side of
[`v1-design.md`](v1-design.md) §3 (properties), §4 (actions) and §5
(events, variables, conditionals, commands); the Lua side is
`src/vizio_smartcast/vz/rows.lua`, `vz/programming.lua` and `vz/actions.lua`.

The actions, commands, conditionals and events below were generated from
the Lua tables (`actions.ACTIONS`, `programming.COMMANDS`,
`programming.CONDITIONALS`, `programming.EVENTS`), so names, ids, items and
ranges are the ones the handlers know. `tests/spec/vz_programming_spec.lua`
and `tests/spec/vz_actions_spec.lua` read this file and fail when a fragment
and its table disagree; they read `driver.xml` the same way once it declares
the elements, so the pasted copy is held to the same check.

Every element was checked against the SDK's XML reference
(`~/c4-tools/reference/docs-driverworks-xml/source/includes/`, cited XML)
and the Fundamentals guide
(`~/c4-tools/reference/docs-driverworks-fundamentals/source/includes/`,
cited FUND). Paths below are relative to those folders.

## 1. Where each fragment goes

The parents, per XML `7_xml_data_hierarchy/_0-header.md`: `<properties>`,
`<actions>`, `<commands>` and `<conditionals>` inside `<config>`;
`<events>` directly inside `<devicedata>`, beside `<connections>` (XML
`40_events_xml/_5-events.md`). The order of the children of one element does
not matter to Composer (the owner's Hue and AWOL drivers put `sort_order`
before `params`; the hierarchy page lists it after).

```xml
<devicedata>
	...
	<config>
		<script jit="1" file="driver.lua"/>
		<documentation file="www/documentation.html"/>
		<properties> ... section 2 ... </properties>
		<actions> ... section 3 ... </actions>
		<commands> ... section 4 ... </commands>
		<conditionals> ... section 5 ... </conditionals>
	</config>
	<events> ... section 6 ... </events>
	<connections> ... </connections>
</devicedata>
```

## 2. Properties (v1-design §3, in its order)

Checked against XML `20_properties/`: `_10-property.md` (the element),
`_15-name.md`, `_20-type.md` (`STRING`, `LIST`, `RANGED_INTEGER`),
`_25-readonly.md` (information rows read-only), `_30-tooltip.md`,
`_35-default.md`, `_40-minimum.md`, `_45-maximum.md`, `_50-items.md` and
`_51-item.md` (a LIST's items; at most six, here two); FUND
`15_composerpro_interface_into_the_sdk/_1-PROPERTIES.md` for the types.
Information rows are read-only and every editable row has a tooltip (T53).
Writable rows are frozen in name and type from the first release (EC4 §7);
read-only rows may change later (FUND
`14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`: properties
may be added and removed).

Owners: Driver Version and the Debug Mode row are the scaffold's (Debug
Mode's handler with its 4-hour auto-off is `rows:debug_mode`, section 8);
TV Address, Found By, Find And Follow Address, TV Identity and MAC Addresses
are `vz.address`'s (`address.PROP_*`); the two delays are `vz.power`'s
(`power.PROPERTIES`, same names, ranges and defaults); the rest are
`vz.rows`' (`rows.NAMES`; Power State's text is `vz.power`'s, written
through `rows:set`). The DEV-ONLY block stays as the scaffold has it, after
Debug Mode.

```xml
		<properties>
			<property>
				<name>Driver Version</name>
				<type>STRING</type>
				<readonly>true</readonly>
				<default></default>
			</property>
			<property>
				<name>Status</name>
				<type>STRING</type>
				<readonly>true</readonly>
				<default></default>
				<tooltip>What the driver is doing, or what is wrong and what to do</tooltip>
			</property>
			<property>
				<name>Last Action</name>
				<type>STRING</type>
				<readonly>true</readonly>
				<default></default>
				<tooltip>The outcome of the last action or command; the whole text is in the Lua log</tooltip>
			</property>
			<property>
				<name>Power State</name>
				<type>STRING</type>
				<readonly>true</readonly>
				<default></default>
				<tooltip>On, Standby or Unknown, as the TV reports it</tooltip>
			</property>
			<property>
				<name>Power Mode</name>
				<type>STRING</type>
				<readonly>true</readonly>
				<default></default>
				<tooltip>The TV's own Power Mode setting: in Eco the TV cannot be turned on over the network (see Use Quick Start Mode)</tooltip>
			</property>
			<property>
				<name>Current Input</name>
				<type>STRING</type>
				<readonly>true</readonly>
				<default></default>
			</property>
			<property>
				<name>Current App</name>
				<type>STRING</type>
				<readonly>true</readonly>
				<default></default>
			</property>
			<property>
				<name>Volume</name>
				<type>STRING</type>
				<readonly>true</readonly>
				<default></default>
			</property>
			<property>
				<name>TV</name>
				<type>STRING</type>
				<readonly>true</readonly>
				<default></default>
				<tooltip>Model, firmware and API version, as the TV reports them</tooltip>
			</property>
			<property>
				<name>Pairing</name>
				<type>STRING</type>
				<readonly>true</readonly>
				<default></default>
				<tooltip>Pair with the actions Pair TV, then Enter PIN with the PIN the TV shows</tooltip>
			</property>
			<property>
				<name>TV Address</name>
				<type>STRING</type>
				<readonly>false</readonly>
				<default></default>
				<tooltip>Leave empty and the driver finds the TV; an address typed here is used instead</tooltip>
			</property>
			<property>
				<name>Found By</name>
				<type>STRING</type>
				<readonly>true</readonly>
				<default></default>
			</property>
			<property>
				<name>Find And Follow Address</name>
				<type>LIST</type>
				<readonly>false</readonly>
				<items>
					<item>On</item>
					<item>Off</item>
				</items>
				<default>On</default>
				<tooltip>On: the driver finds the TV and follows it to a new address. Off: no search, no follow</tooltip>
			</property>
			<property>
				<name>TV Identity</name>
				<type>STRING</type>
				<readonly>true</readonly>
				<default></default>
			</property>
			<property>
				<name>MAC Addresses</name>
				<type>STRING</type>
				<readonly>true</readonly>
				<default></default>
			</property>
			<property>
				<name>Inputs</name>
				<type>STRING</type>
				<readonly>true</readonly>
				<default></default>
				<tooltip>The Control4 source bound to each input and the TV's own name for it; the full list is in the Lua log</tooltip>
			</property>
			<property>
				<name>Input Switch Delay (s)</name>
				<type>RANGED_INTEGER</type>
				<readonly>false</readonly>
				<minimum>0</minimum>
				<maximum>10</maximum>
				<default>2</default>
				<tooltip>Seconds between the TV turning on and the driver switching its input</tooltip>
			</property>
			<property>
				<name>Power On Delay (s)</name>
				<type>RANGED_INTEGER</type>
				<readonly>false</readonly>
				<minimum>0</minimum>
				<maximum>30</maximum>
				<default>0</default>
				<tooltip>Seconds Control4 is told to wait after the TV reports on, before the room goes on</tooltip>
			</property>
			<property>
				<name>Debug Mode</name>
				<type>LIST</type>
				<readonly>false</readonly>
				<items>
					<item>Off</item>
					<item>On</item>
				</items>
				<default>Off</default>
				<tooltip>On logs everything to the Lua log; it turns itself Off after 4 hours</tooltip>
			</property>
			<!-- DEV-ONLY BEGIN: tools/build.sh strips this block from release
				 builds (docs/dev-loop.md); development builds keep it. -->
			<property>
				<name>Dev Server</name>
				<default></default>
				<type>STRING</type>
				<readonly>false</readonly>
			</property>
			<!-- DEV-ONLY END -->
		</properties>
```

## 3. Actions (v1-design §4)

Checked against XML `30_actions/`: `_10-action.md`, `_15-name.md`,
`_20-command.md` (the command is what reaches the driver), `_25-params.md`,
`_30-param.md`, `_35-paramname.md`, `_40-paramtype.md` (`STRING`, `LIST`),
`_45-sortorder.md` and `_50-paramdefault.md`; FUND
`15_composerpro_interface_into_the_sdk/_6-ACTIONS.md` (if one action has a
`sort_order`, all need one, each unique: T59) and FUND
`12.3_custom_select_implementation/_1-Overview.md` (an action arrives as
`ExecuteCommand("LUA_ACTION", params)` with `params.ACTION` = its
`<command>` and each parameter under its name). Each `<command>` is the
action's own name, so `common/dispatch.lua` finds it in `dispatch.actions`
under the name with `_` for each space (`Find_TV`, `Use_This_Address`),
where `actions:register(dispatch)` puts it. `sort_order` (OS 3.3.0, the
driver's minimum: R02 §12) counts from 0.

- `Enter PIN`'s `PIN` is a STRING (a RANGED_INTEGER would drop a leading
  zero); never a property (D5) and never logged.
- `Forget Pairing`'s `Confirm` is an addition to §4 (the owner's Hue
  pattern): an accidental click would cost a PIN read at the TV. Its handler
  forgets only on "Yes, forget", and forgets at once when the parameter is
  absent, so dropping the parameter from the XML needs no Lua change.
- `Use This Address`'s `Address`: an IPv4 address, or empty for the only TV
  the last Find TV listed (`vz.address`'s `use(nil)`).

```xml
		<actions>
			<action>
				<name>Find TV</name>
				<command>Find TV</command>
				<sort_order>0</sort_order>
			</action>
			<action>
				<name>Pair TV</name>
				<command>Pair TV</command>
				<sort_order>1</sort_order>
			</action>
			<action>
				<name>Enter PIN</name>
				<command>Enter PIN</command>
				<sort_order>2</sort_order>
				<params>
					<param>
						<name>PIN</name>
						<type>STRING</type>
					</param>
				</params>
			</action>
			<action>
				<name>Cancel Pairing</name>
				<command>Cancel Pairing</command>
				<sort_order>3</sort_order>
			</action>
			<action>
				<name>Forget Pairing</name>
				<command>Forget Pairing</command>
				<sort_order>4</sort_order>
				<params>
					<param>
						<name>Confirm</name>
						<type>LIST</type>
						<items>
							<item>No</item>
							<item>Yes, forget</item>
						</items>
						<default>No</default>
					</param>
				</params>
			</action>
			<action>
				<name>Use This Address</name>
				<command>Use This Address</command>
				<sort_order>5</sort_order>
				<params>
					<param>
						<name>Address</name>
						<type>STRING</type>
					</param>
				</params>
			</action>
			<action>
				<name>Use Quick Start Mode</name>
				<command>Use Quick Start Mode</command>
				<sort_order>6</sort_order>
			</action>
			<action>
				<name>Use Last Input At Power On</name>
				<command>Use Last Input At Power On</command>
				<sort_order>7</sort_order>
			</action>
			<action>
				<name>Restart TV</name>
				<command>Restart TV</command>
				<sort_order>8</sort_order>
			</action>
			<action>
				<name>Refresh</name>
				<command>Refresh</command>
				<sort_order>9</sort_order>
			</action>
			<action>
				<name>Test Connection</name>
				<command>Test Connection</command>
				<sort_order>10</sort_order>
			</action>
			<action>
				<name>Diagnostics</name>
				<command>Diagnostics</command>
				<sort_order>11</sort_order>
			</action>
		</actions>
```

## 4. Commands (v1-design §5)

Checked against XML `35_commands_xml/`: `_10-command.md`, `_15-name.md`
(the name is ExecuteCommand's first argument), `_20-description.md`
(`NAME` and `PARAMn` macros), `_25-sortorder.md`, `_30-params.md`,
`_35-param.md` and `_40-type.md` (`LIST`, `RANGED_INTEGER`, `STRING`,
`DYNAMIC_LIST`); FUND `9_commands/_1-COMMANDS.md` for the `minimum` and
`maximum` of a ranged parameter, the `items` of a LIST, and
`GetCommandParamList(commandName, paramName)`, which a `DYNAMIC_LIST` needs.
Names and parameters never change once released (T70, T83). The parameter
values reach ExecuteCommand under the parameter names (`App`, `Key`,
`Level`, ...).

- `Set Picture Mode`'s `Mode` and `Sleep Timer`'s `Time` are DYNAMIC_LIST:
  the TV's own choices (its menu's ELEMENTS, or deviceinfo's
  `SYSTEM_PICTURE_MODES`), which no static list can hold. `driver.lua`
  defines the global `GetCommandParamList(commandName, paramName)` as
  `programming:param_list(commandName, paramName)`; before the TV's list is
  known it answers one item, "(not read yet: turn the TV on, then run
  Refresh)", which the handler refuses. The owner's Hue sync box driver uses
  the same element on the house's OS 3.4.3.
- `Launch App`'s items are `vz.apps`' catalogue in its order, after
  "SmartCast Home" (the HOME key: Home's launch message differs by platform).
- `Launch Custom App` sends a MESSAGE only when it is the catalogue's own
  for that app (`vz.apps.launchable`: a URL message would make the TV load a
  page, R01 §7); leave it empty.
- `Send Key`'s items are every `vz.keys` name, by a label (`Volume Up` for
  `VOL_UP`); the handler takes a label or a key name. The forbidden codes
  (4,17) and (11,2) are in no list. `Power On` and `Power Off` go through
  `vz.power`, never as a bare key (contract §1.4).
- `Select Input` and `Set Volume` go through `vz.tvproxy` (`SET_INPUT`,
  `SET_VOLUME_LEVEL`), so they take the proxy's path; Select Input bypasses
  Control4's pathing, as its description says (R02 §13.4).
- `Bass`, `Treble` and `Balance` carry the ranges R01 §6 reports (-12..12,
  -50..50); the handler writes only within the TV's own MINIMUM..MAXIMUM, and
  only when the TV's menu has the item ("if the TV offers it"). `Restart TV`
  likewise.

```xml
		<commands>
			<command>
				<name>Launch App</name>
				<description>Launch PARAM1 on NAME</description>
				<sort_order>0</sort_order>
				<params>
					<param>
						<name>App</name>
						<type>LIST</type>
						<items>
							<item>SmartCast Home</item>
							<item>Netflix</item>
							<item>YouTube</item>
							<item>Prime Video</item>
							<item>Disney+</item>
							<item>Hulu</item>
							<item>HBO Max</item>
							<item>Apple TV+</item>
							<item>Paramount+</item>
							<item>Peacock</item>
							<item>YouTube TV</item>
							<item>Plex</item>
							<item>Pluto TV</item>
							<item>Tubi</item>
							<item>Fandango at Home</item>
							<item>WatchFree+</item>
							<item>WatchFree+ On Demand</item>
							<item>Haystack News</item>
							<item>Crackle</item>
							<item>iHeartRadio</item>
							<item>Pandora</item>
							<item>Sling TV</item>
							<item>Starz</item>
							<item>XUMO</item>
							<item>Acorn TV</item>
							<item>Adventure 2 Learning</item>
							<item>Amazon Music</item>
							<item>AsianCrush</item>
							<item>Blackdove</item>
							<item>CBS News</item>
							<item>ConTV</item>
							<item>Curiosity Stream</item>
							<item>Dark Matter TV</item>
							<item>DAZN</item>
							<item>Dove Channel</item>
							<item>FilmRise</item>
							<item>Flixfling</item>
							<item>Free Games by Play.Works</item>
							<item>HappyKids.tv</item>
							<item>Local Now</item>
							<item>Love Destination</item>
							<item>MagellanTV</item>
							<item>Movies Anywhere</item>
							<item>NBC</item>
							<item>Newsy</item>
							<item>Party Tyme Karaoke</item>
							<item>PBS Kids</item>
							<item>Redbox</item>
							<item>Row8</item>
							<item>Sesame Street</item>
							<item>Toon Goggles</item>
						</items>
					</param>
				</params>
			</command>
			<command>
				<name>Launch Custom App</name>
				<description>Launch app PARAM2 of name space PARAM1 on NAME (message PARAM3: leave empty)</description>
				<sort_order>1</sort_order>
				<params>
					<param>
						<name>NAME_SPACE</name>
						<type>RANGED_INTEGER</type>
						<minimum>0</minimum>
						<maximum>255</maximum>
					</param>
					<param>
						<name>APP_ID</name>
						<type>STRING</type>
					</param>
					<param>
						<name>MESSAGE</name>
						<type>STRING</type>
					</param>
				</params>
			</command>
			<command>
				<name>Send Key</name>
				<description>Press PARAM1 on the remote of NAME</description>
				<sort_order>2</sort_order>
				<params>
					<param>
						<name>Key</name>
						<type>LIST</type>
						<items>
							<item>Power On</item>
							<item>Power Off</item>
							<item>Volume Up</item>
							<item>Volume Down</item>
							<item>Mute On</item>
							<item>Mute Off</item>
							<item>Mute Toggle</item>
							<item>Up</item>
							<item>Down</item>
							<item>Left</item>
							<item>Right</item>
							<item>OK</item>
							<item>Back</item>
							<item>Menu</item>
							<item>Info</item>
							<item>Home</item>
							<item>SmartCast</item>
							<item>Closed Captions</item>
							<item>Exit</item>
							<item>Play</item>
							<item>Pause</item>
							<item>Fast Forward</item>
							<item>Rewind</item>
							<item>Stop</item>
							<item>Next</item>
							<item>Previous</item>
							<item>Channel Up</item>
							<item>Channel Down</item>
							<item>Previous Channel</item>
							<item>Picture Mode</item>
							<item>Wide</item>
							<item>Picture Size</item>
							<item>Next Input</item>
							<item>0</item>
							<item>1</item>
							<item>2</item>
							<item>3</item>
							<item>4</item>
							<item>5</item>
							<item>6</item>
							<item>7</item>
							<item>8</item>
							<item>9</item>
						</items>
					</param>
				</params>
			</command>
			<command>
				<name>Type Text</name>
				<description>Type PARAM1 into the text field shown on NAME</description>
				<sort_order>3</sort_order>
				<params>
					<param>
						<name>Text</name>
						<type>STRING</type>
					</param>
				</params>
			</command>
			<command>
				<name>Set Volume</name>
				<description>Set the volume of NAME to PARAM1</description>
				<sort_order>4</sort_order>
				<params>
					<param>
						<name>Level</name>
						<type>RANGED_INTEGER</type>
						<minimum>0</minimum>
						<maximum>100</maximum>
					</param>
				</params>
			</command>
			<command>
				<name>Set Picture Mode</name>
				<description>Set the picture mode of NAME to PARAM1</description>
				<sort_order>5</sort_order>
				<params>
					<param>
						<name>Mode</name>
						<type>DYNAMIC_LIST</type>
					</param>
				</params>
			</command>
			<command>
				<name>Blank Screen On</name>
				<description>Turn the picture of NAME off and keep the sound</description>
				<sort_order>6</sort_order>
			</command>
			<command>
				<name>Blank Screen Off</name>
				<description>Turn the picture of NAME back on (presses Back)</description>
				<sort_order>7</sort_order>
			</command>
			<command>
				<name>Sleep Timer</name>
				<description>Set the sleep timer of NAME to PARAM1</description>
				<sort_order>8</sort_order>
				<params>
					<param>
						<name>Time</name>
						<type>DYNAMIC_LIST</type>
					</param>
				</params>
			</command>
			<command>
				<name>Select Input</name>
				<description>Switch NAME to PARAM1, turning it on if needed (the Control4 room does not follow)</description>
				<sort_order>9</sort_order>
				<params>
					<param>
						<name>Input</name>
						<type>LIST</type>
						<items>
							<item>HDMI 1</item>
							<item>HDMI 2</item>
							<item>HDMI 3</item>
							<item>HDMI 4</item>
							<item>Component</item>
						</items>
					</param>
				</params>
			</command>
			<command>
				<name>Restart TV</name>
				<description>Restart NAME (if the TV offers it)</description>
				<sort_order>10</sort_order>
			</command>
			<command>
				<name>Bass</name>
				<description>Set the bass of NAME to PARAM1 (if the TV offers it)</description>
				<sort_order>11</sort_order>
				<params>
					<param>
						<name>Level</name>
						<type>RANGED_INTEGER</type>
						<minimum>-12</minimum>
						<maximum>12</maximum>
					</param>
				</params>
			</command>
			<command>
				<name>Treble</name>
				<description>Set the treble of NAME to PARAM1 (if the TV offers it)</description>
				<sort_order>12</sort_order>
				<params>
					<param>
						<name>Level</name>
						<type>RANGED_INTEGER</type>
						<minimum>-12</minimum>
						<maximum>12</maximum>
					</param>
				</params>
			</command>
			<command>
				<name>Balance</name>
				<description>Set the balance of NAME to PARAM1 (if the TV offers it)</description>
				<sort_order>13</sort_order>
				<params>
					<param>
						<name>Level</name>
						<type>RANGED_INTEGER</type>
						<minimum>-50</minimum>
						<maximum>50</maximum>
					</param>
				</params>
			</command>
		</commands>
```

## 5. Conditionals (v1-design §5)

Checked against XML `25_conditionals_xml/`: `_10-conditional.md`,
`_15-id.md` (ids from 0), `_20-name.md` (TestCondition's first argument),
`_25-type.md` (`BOOL`, `LIST`, `STRING`), `_30-conditionstatement.md`,
`_35-description.md` (`NAME`, `LOGIC`, `STRING` macros), `_40-truetext.md`,
`_45-falsetext.md`, `_60-items.md`; FUND
`10_conditionals/_11-SORTINGCONDITIONALS.md` (`sort_order`, OS 3.2.0) and
`_4-USINGTHETESTCONDITIONFUNCTION.md` (`TestCondition(name, tParams)`
returns a boolean; a LIST or STRING passes `VALUE` and `LOGIC`, EQUAL or
NOT_EQUAL; a BOOL's `VALUE` is its true or false text). Static lists only:
dynamic conditionals are OS 4.1 (FUND `_2.5-DYNAMICCONDITIONAL.md`).

`driver.lua` defines `TestCondition(name, params)` as
`programming:test(name, params)`. `CURRENT_INPUT` lists the five inputs of
v1-design §2 and, added, `SmartCast` (the app input), so programming can
ask whether an app is on screen.

```xml
		<conditionals>
			<conditional>
				<id>0</id>
				<name>IS_ON</name>
				<type>BOOL</type>
				<condition_statement>TV is on</condition_statement>
				<description>NAME is on is STRING</description>
				<true_text>True</true_text>
				<false_text>False</false_text>
				<sort_order>0</sort_order>
			</conditional>
			<conditional>
				<id>1</id>
				<name>CURRENT_INPUT</name>
				<type>LIST</type>
				<condition_statement>Current input</condition_statement>
				<description>NAME current input is LOGIC STRING</description>
				<items>
					<item>HDMI 1</item>
					<item>HDMI 2</item>
					<item>HDMI 3</item>
					<item>HDMI 4</item>
					<item>Component</item>
					<item>SmartCast</item>
				</items>
				<sort_order>1</sort_order>
			</conditional>
			<conditional>
				<id>2</id>
				<name>CURRENT_APP</name>
				<type>STRING</type>
				<condition_statement>Current app</condition_statement>
				<description>NAME current app is LOGIC STRING</description>
				<sort_order>2</sort_order>
			</conditional>
			<conditional>
				<id>3</id>
				<name>IS_MUTED</name>
				<type>BOOL</type>
				<condition_statement>TV is muted</condition_statement>
				<description>NAME is muted is STRING</description>
				<true_text>True</true_text>
				<false_text>False</false_text>
				<sort_order>3</sort_order>
			</conditional>
			<conditional>
				<id>4</id>
				<name>IS_ONLINE</name>
				<type>BOOL</type>
				<condition_statement>TV answers on the network</condition_statement>
				<description>NAME answers on the network is STRING</description>
				<true_text>True</true_text>
				<false_text>False</false_text>
				<sort_order>4</sort_order>
			</conditional>
		</conditionals>
```

## 6. Events (v1-design §5)

Checked against XML `40_events_xml/`: `_10-event.md`, `_15-id.md` (ids
from 0, required), `_20-name.md`, `_25-description.md` (`NAME`, read after
"When"), `_30-sortorder.md`; FUND
`12.5_Events/_10-SORTINGEVENTSINCOMPOSERPRO.md`. Ids are fixed for ever
(T66, T83). Fired only with `C4:FireEventByID` (API
`7_event/_4-FireEventByID.md`, never in OnDriverInit), through
`programming:fire(name)`.

```xml
	<events>
		<event>
			<id>0</id>
			<name>Powered On</name>
			<description>When NAME is turned on</description>
			<sort_order>0</sort_order>
		</event>
		<event>
			<id>1</id>
			<name>Powered Off</name>
			<description>When NAME is turned off</description>
			<sort_order>1</sort_order>
		</event>
		<event>
			<id>2</id>
			<name>Turned On Outside Control4</name>
			<description>When NAME is turned on outside Control4 (its own remote, casting, CEC)</description>
			<sort_order>2</sort_order>
		</event>
		<event>
			<id>3</id>
			<name>Turned Off Outside Control4</name>
			<description>When NAME is turned off outside Control4 (its own remote, auto power-off)</description>
			<sort_order>3</sort_order>
		</event>
		<event>
			<id>4</id>
			<name>Input Changed</name>
			<description>When the input of NAME changes</description>
			<sort_order>4</sort_order>
		</event>
		<event>
			<id>5</id>
			<name>Input Changed Outside Control4</name>
			<description>When the input of NAME is changed outside Control4</description>
			<sort_order>5</sort_order>
		</event>
		<event>
			<id>6</id>
			<name>App Changed</name>
			<description>When the app running on NAME changes</description>
			<sort_order>6</sort_order>
		</event>
		<event>
			<id>7</id>
			<name>Volume Changed</name>
			<description>When the volume of NAME changes</description>
			<sort_order>7</sort_order>
		</event>
		<event>
			<id>8</id>
			<name>Mute Changed</name>
			<description>When NAME is muted or unmuted</description>
			<sort_order>8</sort_order>
		</event>
		<event>
			<id>9</id>
			<name>Went Offline</name>
			<description>When NAME stops answering on the network</description>
			<sort_order>9</sort_order>
		</event>
		<event>
			<id>10</id>
			<name>Came Online</name>
			<description>When NAME answers on the network again</description>
			<sort_order>10</sort_order>
		</event>
		<event>
			<id>11</id>
			<name>Pairing Lost</name>
			<description>When NAME no longer accepts the driver's pairing (run Pair TV)</description>
			<sort_order>11</sort_order>
		</event>
		<event>
			<id>12</id>
			<name>Power-On Failed</name>
			<description>When NAME does not turn on when asked</description>
			<sort_order>12</sort_order>
		</event>
		<event>
			<id>13</id>
			<name>Address Changed</name>
			<description>When the network address of NAME changes</description>
			<sort_order>13</sort_order>
		</event>
	</events>
```

Who fires which (one writer per event): `vz.power` 0, 1 and 12;
`vz.tvproxy` 2, 3 and 5; `vz.programming` 4, 6, 7, 8, 9 and 10 from the
poll's changes and the proxy's read-backs; `driver.lua` 11 (vz.client's
`on_auth_lost`, after vz.address's recheck) and 13 (vz.address's
`on_address_changed`), both through `programming:fire`.

## 7. Variables (v1-design §5; no XML)

Variables are not declared in `driver.xml`: `OnDriverInit` adds them with
`C4:AddVariable(name, value, type, true, false)` (read-only, shown), always
in this order, because programming refers to the ids AddVariable hands out
in order (API `36_variable/_1-AddVariable.md`; safe in OnDriverInit per API
`22_miscellaneous/_25.2-SafeUsageTable.md`). The call is
`programming.add_variables()`, which seeds each from the values last seen
(persisted under `vz.seen`), so a restart shows no change (EC4 T6).

| Order | Name | Type | Default | Written by |
| --- | --- | --- | --- | --- |
| 1 | POWER | BOOL ("1"/"0") | "0" | vz.power (`set_var`) |
| 2 | INPUT | STRING (the CNAME, "hdmi2") | "" | vz.programming |
| 3 | INPUT_NAME | STRING ("HDMI 2", "SmartCast") | "" | vz.programming |
| 4 | APP | STRING ("Netflix", "Unknown app (2/37)", "" for none) | "" | vz.programming |
| 5 | VOLUME | NUMBER (0..100) | "0" | vz.programming |
| 6 | MUTE | BOOL | "0" | vz.programming |
| 7 | ONLINE | BOOL | "0" | vz.programming |
| 8 | POWER_MODE | STRING ("Quick Start", "Eco", "Unknown") | "Unknown" | vz.programming, from vz.actions' menu read |

## 8. Lua entry points the fragments need

These live in `driver.lua` (the coordinator's); `.luacheckrc` lists
`TestCondition` already and needs `GetCommandParamList` added to the
driver's globals.

```lua
-- OnDriverInit
seeds = programming_mod.add_variables({ log = log })

-- OnDriverLateInit, once the objects exist
actions:register(dispatch)        -- dispatch.actions["Find_TV"], ...
programming:register(dispatch)    -- dispatch.commands["Launch_App"], ...
dispatch.properties["Debug_Mode"] = function(value) rows:debug_mode(value) end

function TestCondition(name, params) return programming:test(name, params) end
function GetCommandParamList(command, param) return programming:param_list(command, param) end
```
