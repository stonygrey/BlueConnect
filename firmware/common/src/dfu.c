/* Copyright © 2026 Stony Grey LLC.
 * SPDX-License-Identifier: MIT
 */

#include "dfu.h"

#include <string.h>

#include <zephyr/kernel.h>
#include <zephyr/logging/log.h>
#include <zephyr/net_buf.h>
#include <zephyr/sys/reboot.h>
#include <zephyr/sys/atomic.h>
#include <zephyr/sys/byteorder.h>
#include <zephyr/dfu/mcuboot.h>
#include <zephyr/mgmt/mcumgr/mgmt/mgmt.h>
#include <zephyr/mgmt/mcumgr/mgmt/callbacks.h>
#include <zephyr/mgmt/mcumgr/grp/img_mgmt/img_mgmt.h>
#include <zephyr/mgmt/mcumgr/grp/img_mgmt/img_mgmt_callbacks.h>
#include <zephyr/mgmt/mcumgr/smp/smp.h>
#include <zephyr/mgmt/mcumgr/transport/smp.h>

#include <mgmt/mcumgr/transport/smp_internal.h>

LOG_MODULE_REGISTER(dfu);

BUILD_ASSERT(CONFIG_MCUMGR_TRANSPORT_NETBUF_SIZE >= DFU_FRAME_MAX,
	     "MCUmgr buffers must be as long as the longest frame");

#define SMP_HEADER_LEN 8

/* The slowest request is the first upload chunk on the nRF52840, which erases
 * flash pages before it writes.
 */
#define DFU_REPLY_SECONDS 30

/* MCUboot exchanges the slots back at the next reset unless the running image
 * is confirmed. A client confirms it with an MCUmgr image command after it has
 * opened a Noise session, which shows that the new firmware still accepts its
 * registration. If no confirm arrives in this time, the device resets.
 */
#define DFU_CONFIRM_MINUTES 5

static struct smp_transport transport;

/* Set when the first chunk of an image upload has passed upload_check. */
static atomic_t upload_started;

static K_SEM_DEFINE(replied, 0, 1);
static K_MUTEX_DEFINE(reply_lock);

/* Where dfu_output writes the reply. NULL when no caller is waiting. */
static uint8_t *reply;
static size_t reply_cap;
static size_t reply_len;

/* Called on MCUmgr's work queue with the reply to the frame last passed in. */
static int dfu_output(struct net_buf *nb)
{
	k_mutex_lock(&reply_lock, K_FOREVER);

	if (reply && nb->len <= reply_cap) {
		memcpy(reply, nb->data, nb->len);
		reply_len = nb->len;
		reply = NULL;
		k_sem_give(&replied);
	}

	k_mutex_unlock(&reply_lock);
	smp_packet_free(nb);

	return 0;
}

/* MCUmgr splits a reply longer than this into several frames. The value is the
 * buffer size, so a reply is always one frame.
 */
static uint16_t dfu_get_mtu(const struct net_buf *nb)
{
	ARG_UNUSED(nb);

	return DFU_FRAME_MAX;
}

bool dfu_upload_started(void)
{
	return atomic_set(&upload_started, 0) != 0;
}

enum dfu_result dfu_exchange(const uint8_t *req, size_t req_len,
			     uint8_t *rsp, size_t rsp_cap, size_t *rsp_len)
{
	struct net_buf *nb;

	if (req_len < SMP_HEADER_LEN || req_len > DFU_FRAME_MAX) {
		return DFU_INVALID;
	}

	nb = smp_packet_alloc();
	if (!nb) {
		return DFU_FAILED;
	}

	if (req_len > net_buf_tailroom(nb)) {
		smp_packet_free(nb);
		return DFU_INVALID;
	}

	net_buf_add_mem(nb, req, req_len);

	k_mutex_lock(&reply_lock, K_FOREVER);
	k_sem_reset(&replied);
	reply = rsp;
	reply_cap = rsp_cap;
	k_mutex_unlock(&reply_lock);

	smp_rx_req(&transport, nb);

	int err = k_sem_take(&replied, K_SECONDS(DFU_REPLY_SECONDS));

	k_mutex_lock(&reply_lock, K_FOREVER);
	reply = NULL;
	/* The reply may have arrived between the timeout and the lock. */
	if (err && k_sem_take(&replied, K_NO_WAIT) == 0) {
		err = 0;
	}
	*rsp_len = reply_len;
	k_mutex_unlock(&reply_lock);

	if (err) {
		LOG_WRN("MCUmgr did not reply");
		return DFU_FAILED;
	}

	return DFU_OK;
}

/* The MCUboot image header: the magic number at offset 0 and the version at
 * offset 20 (major, minor, 16-bit revision, 32-bit build number).
 */
#define IMAGE_MAGIC 0x96f3b83d
#define IMAGE_VERSION_OFFSET 20
#define IMAGE_VERSION_END 28

/* Called by MCUmgr for each upload chunk. The first chunk holds the image
 * header. An image whose version is not higher than the running image's is
 * refused here, before any of it is written. MCUboot would refuse to install
 * it after the reset, once the whole image had been sent.
 */
static enum mgmt_cb_return upload_check(uint32_t event, enum mgmt_cb_return prev_status,
					int32_t *rc, uint16_t *group, bool *abort_more,
					void *data, size_t data_size)
{
	const struct img_mgmt_upload_check *check = data;
	const struct img_mgmt_upload_req *req = check->req;
	struct image_version running;
	struct image_version sent;

	ARG_UNUSED(event);
	ARG_UNUSED(prev_status);
	ARG_UNUSED(abort_more);
	ARG_UNUSED(data_size);

	if (req->off != 0) {
		return MGMT_CB_OK;
	}

	*group = MGMT_GROUP_ID_IMAGE;

	if (req->img_data.len < IMAGE_VERSION_END ||
	    sys_get_le32(req->img_data.value) != IMAGE_MAGIC) {
		*rc = IMG_MGMT_ERR_INVALID_IMAGE_HEADER_MAGIC;
		return MGMT_CB_ERROR_ERR;
	}

	sent.iv_major = req->img_data.value[IMAGE_VERSION_OFFSET];
	sent.iv_minor = req->img_data.value[IMAGE_VERSION_OFFSET + 1];
	sent.iv_revision = sys_get_le16(&req->img_data.value[IMAGE_VERSION_OFFSET + 2]);
	sent.iv_build_num = sys_get_le32(&req->img_data.value[IMAGE_VERSION_OFFSET + 4]);

	if (img_mgmt_my_version(&running) != 0) {
		*rc = IMG_MGMT_ERR_VERSION_GET_FAILED;
		return MGMT_CB_ERROR_ERR;
	}

	if (img_mgmt_vercmp(&running, &sent) >= 0) {
		LOG_WRN("Upload refused: version %u.%u.%u is not higher than %u.%u.%u",
			sent.iv_major, sent.iv_minor, sent.iv_revision,
			running.iv_major, running.iv_minor, running.iv_revision);
		*rc = IMG_MGMT_ERR_CURRENT_VERSION_IS_NEWER;
		return MGMT_CB_ERROR_ERR;
	}

	atomic_set(&upload_started, 1);

	return MGMT_CB_OK;
}

static struct mgmt_callback upload_check_callback = {
	.callback = upload_check,
	.event_id = MGMT_EVT_OP_IMG_MGMT_DFU_CHUNK,
};

static void confirm_expired(struct k_work *work)
{
	ARG_UNUSED(work);

	if (boot_is_img_confirmed()) {
		return;
	}

	LOG_WRN("Image not confirmed in %d min; resetting to the previous image",
		DFU_CONFIRM_MINUTES);
	sys_reboot(SYS_REBOOT_COLD);
}

static K_WORK_DELAYABLE_DEFINE(confirm_work, confirm_expired);

void dfu_init(void)
{
	transport.functions.output = dfu_output;
	transport.functions.get_mtu = dfu_get_mtu;

	int err = smp_transport_init(&transport);

	if (err) {
		LOG_ERR("MCUmgr transport init failed (err %d)", err);
	}

	mgmt_callback_register(&upload_check_callback);

	/* MCUboot reports a pending revert only for an image it exchanged in on
	 * trial. An image written over J-Link is also unconfirmed, but nothing
	 * is behind it to go back to, so the timer does not run for it.
	 */
	if (mcuboot_swap_type() == BOOT_SWAP_TYPE_REVERT) {
		LOG_INF("Image is on trial; confirm within %d min", DFU_CONFIRM_MINUTES);
		k_work_schedule(&confirm_work, K_MINUTES(DFU_CONFIRM_MINUTES));
	}
}
