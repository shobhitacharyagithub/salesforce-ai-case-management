trigger CMS_CaseTrigger on Case (before insert, after insert, before update, after update) {
    CMS_CaseTriggerHandler.run();
}
