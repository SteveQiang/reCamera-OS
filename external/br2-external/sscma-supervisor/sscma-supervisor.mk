################################################################################
#
# sscma-supervisor
#
################################################################################

SSCMA_SUPERVISOR_VERSION = 0.2.5
SSCMA_SUPERVISOR_SITE = /appsrc
SSCMA_SUPERVISOR_SITE_METHOD = local
SSCMA_SUPERVISOR_LICENSE = Apache-2.0
SSCMA_SUPERVISOR_DEPENDENCIES = libhv mosquitto

# Configure step: prepare the build environment and run CMake to configure the build
define SSCMA_SUPERVISOR_CONFIGURE_CMDS
	mkdir -p $(@D)/solutions/supervisor/build && \
	cd $(@D)/solutions/supervisor/build && \
	$(BR2_CMAKE) -DSG200X_SDK_PATH=$(shell realpath $(BUILD_DIR)/../../../../) -DWEB=ON -DSYSROOT=${STAGING_DIR} -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=$(TARGET_DIR) ..
endef

# Build step: compile the package using the Makefile in the build directory
define SSCMA_SUPERVISOR_BUILD_CMDS
    $(MAKE) -C $(@D)/solutions/supervisor/build
endef

# Install step: copy the built files to the target directory
define SSCMA_SUPERVISOR_INSTALL_TARGET_CMDS
	# Install the executable file
	$(INSTALL) -D -m 0755 $(@D)/solutions/supervisor/build/supervisor $(TARGET_DIR)/usr/local/bin/supervisor

	# Copy other files from the source directory to the target directory
	cp -r $(@D)/solutions/supervisor/rootfs/* $(TARGET_DIR)/
	# Node-RED layer: upstream flows, palette pin contract and the Studio
	# incremental overlay ship with the supervisor package (no extra buildroot
	# package). main.sh reads the layer from /usr/share/supervisor/nodered and
	# seeds the Node-RED working directory. An older app source still carries the
	# flows inside the supervisor rootfs (copied above), so the layer is optional
	# to keep the package definition usable with both app shapes.
	if [ -d "$(@D)/solutions/sscma-nodered" ]; then \
		$(INSTALL) -d -m 0755 "$(TARGET_DIR)/usr/share/supervisor/nodered"; \
		$(INSTALL) -m 0644 "$(@D)/solutions/sscma-nodered/flows/flows.json" \
			"$(@D)/solutions/sscma-nodered/flows/flows_gimbal.json" \
			"$(TARGET_DIR)/usr/share/supervisor/nodered/"; \
		$(INSTALL) -m 0644 "$(@D)/solutions/sscma-nodered/overlay/studio-overlay.json" \
			"$(TARGET_DIR)/usr/share/supervisor/nodered/"; \
		$(INSTALL) -m 0644 "$(@D)/solutions/sscma-nodered/palette/pins.json" \
			"$(TARGET_DIR)/usr/share/supervisor/nodered/"; \
		$(INSTALL) -m 0755 "$(@D)/solutions/sscma-nodered/scripts/apply-overlay.js" \
			"$(TARGET_DIR)/usr/share/supervisor/nodered/"; \
		$(INSTALL) -m 0755 "$(@D)/solutions/sscma-nodered/assets/inject-studio-return.sh" \
			"$(TARGET_DIR)/usr/share/supervisor/nodered/"; \
		$(INSTALL) -m 0644 "$(@D)/solutions/sscma-nodered/assets/studio-return.js" \
			"$(@D)/solutions/sscma-nodered/assets/studio-return.css" \
			"$(@D)/solutions/sscma-nodered/assets/custom.css" \
			"$(TARGET_DIR)/usr/share/supervisor/nodered/"; \
		$(INSTALL) -d -m 0755 "$(TARGET_DIR)/home/recamera/.node-red"; \
		$(INSTALL) -m 0644 "$(@D)/solutions/sscma-nodered/flows/flows.json" \
			"$(TARGET_DIR)/home/recamera/.node-red/flows.json"; \
	else \
		echo "sscma-nodered layer absent (legacy app source); flows ship in the supervisor rootfs"; \
	fi
	# Buildroot may reuse an existing target file and retain its old mode during
	# incremental builds.  These scripts must always be executable in the image.
	chmod 0755 $(TARGET_DIR)/etc/init.d/S02studio-factory $(TARGET_DIR)/etc/init.d/S93sscma-supervisor

endef

$(eval $(generic-package))