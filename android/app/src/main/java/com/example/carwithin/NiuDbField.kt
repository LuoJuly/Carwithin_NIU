package com.example.carwithin

/**
 * `dbcmd2` application-layer field codes recovered from the iOS 5.20.10
 * `manager` binary.
 *
 * Two field tables exist:
 *
 * - V2 table at `0x100523480`
 * - V1 table at `0x101ECB000`
 *
 * The same logical field uses a different wire code per BLE protocol version,
 * so callers pass the negotiated version instead of hard-coding a constant.
 *
 * Verified call sites (each disassembles to `mov w9, #imm; mov x1, x9;
 * bl 0x102d72d18`):
 *
 * ```
 * V1 projectionInfo 0x101ECB9C0  0x2F
 * V2 projectionInfo 0x100524AB4  0x56
 * V1 dbCommand      0x101ECC0C0  0x70
 * V2 dbCommand      0x100524854  0x52
 * V1 appCommand     0x101ECBDD4  0x38
 * V2 appCommand     0x10052586C  0x7F
 * ```
 *
 * This table is only the field selector. The `dbcmd2` request frame layout
 * itself is still unconfirmed; see [NiuInstructionFrame] for the frame family
 * currently used by the read-only probes.
 */
internal enum class NiuDbField(val title: String) {
    PROJECTION_INFO("投屏信息"),
    DB_COMMAND("仪表命令"),
    APP_COMMAND("车端 App 命令"),
    ;

    /**
     * Wire code for the negotiated protocol version.
     *
     * `protocolVersion >= 20` means V2/V21; V1 (10) and older use the legacy
     * table.
     */
    fun code(protocolVersion: Int): Long {
        val isV2 = protocolVersion >= 20
        return when (this) {
            PROJECTION_INFO -> if (isV2) 0x56 else 0x2F
            DB_COMMAND -> if (isV2) 0x52 else 0x70
            APP_COMMAND -> if (isV2) 0x7F else 0x38
        }
    }

    fun describe(protocolVersion: Int): String {
        val table = if (protocolVersion >= 20) "V2" else "V1"
        return "%s · %s · 0x%02X".format(title, table, code(protocolVersion))
    }
}
